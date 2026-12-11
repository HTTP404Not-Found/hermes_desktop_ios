import Foundation
import Observation

/// The grouping the reader picked.
///
/// The desktop groups its conversations four ways (the sidebar filter menu,
/// filter-menu.tsx: date / profile / project / status). The phone keeps the
/// same four; the date grouping is the one it started with.
enum SessionGroupingMode: String, CaseIterable, Identifiable {
    case date
    case project
    case profile
    case status

    var id: String { rawValue }

    var title: String {
        switch self {
        case .date: return "依日期"
        case .project: return "依專案"
        case .profile: return "依設定檔"
        case .status: return "依狀態"
        }
    }

    var systemImage: String {
        switch self {
        case .date: return "clock"
        case .project: return "folder"
        case .profile: return "person"
        case .status: return "pulse"
        }
    }
}

/// The grouping both list surfaces share.
///
/// The chat drawer and the session list are one sidebar on the desktop, so
/// the choice follows the reader from one to the other.
@Observable
final class SessionGroupingStore {
    static let shared = SessionGroupingStore()

    private static let key = "list-grouping"
    private let defaults: UserDefaults

    var mode: SessionGroupingMode {
        didSet { defaults.set(mode.rawValue, forKey: Self.key) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = SessionGroupingMode(rawValue: defaults.string(forKey: Self.key) ?? "") ?? .date
    }
}

extension SessionGrouping {
    /// The groups for the chosen mode.
    static func groups(
        from items: [SessionListItem],
        mode: SessionGroupingMode,
        projects: [HermesProject] = [],
        tree: ProjectTreeSnapshot? = nil,
        currentSessionID: String? = nil,
        now: Date = Date()
    ) -> [SessionGroup] {
        switch mode {
        case .date: return groups(from: items, now: now)
        case .project: return projectGroups(from: items, projects: projects, tree: tree)
        case .profile: return profileGroups(from: items)
        case .status: return statusGroups(from: items, currentSessionID: currentSessionID)
        }
    }

    /// The project lanes.
    ///
    /// A conversation belongs to the project it was moved into (the gateway
    /// files it under `sessions.project_id`); the ones that belong to no
    /// project share a lane of their own.
    ///
    /// When the gateway's project tree is at hand, the tree decides instead:
    /// it owns the membership, the folders and the worktree lanes under each
    /// project (the desktop's rule, workspace-groups.ts:433-520). The
    /// conversation's own `projectID` is the fallback for a conversation the
    /// tree has not heard of.
    static func projectGroups(
        from items: [SessionListItem],
        projects: [HermesProject],
        tree: ProjectTreeSnapshot? = nil
    ) -> [SessionGroup] {
        var rows: [String: [SessionListItem]] = [:]
        for item in items {
            let key = tree?.projectID(for: item.session) ?? item.session.projectKey ?? noProjectKey
            rows[key, default: []].append(item)
        }
        // Every project a conversation names gets a lane, even one the
        // project list has not told us about (the list has not come back
        // yet, the project was archived away or it was deleted): a
        // conversation must never fall out of the list because of a gap in
        // the project list.
        var names: [String: String] = [:]
        for project in projects {
            names[project.id] = project.name
        }
        // The tree's own labels win over the project list: the tree is the
        // gateway's answer, and it knows the auto-discovered repositories the
        // project list never carried (project_tree.py's auto tier).
        for section in tree?.sections ?? [] {
            let label = section.project.label
            guard !label.isEmpty else { continue }
            names[section.project.id] = label
        }
        var groups: [SessionGroup] = []
        for (key, bucket) in rows {
            guard !bucket.isEmpty else { continue }
            if key == noProjectKey {
                groups.append(SessionGroup(
                    key: "project:none",
                    title: "未分組",
                    isHead: false,
                    items: bucket
                ))
                continue
            }
            let name = names[key].flatMap { $0.isEmpty ? nil : $0 } ?? key
            groups.append(SessionGroup(
                key: "project:" + key,
                title: name,
                isHead: false,
                items: bucket
            ))
        }
        // The newest lane first, the way the desktop orders its tree.
        return groups.sorted { newestDate(in: $0.items) > newestDate(in: $1.items) }
    }

    /// One lane per profile.
    static func profileGroups(from items: [SessionListItem]) -> [SessionGroup] {
        var rows: [String: [SessionListItem]] = [:]
        for item in items {
            let profile = (item.session.profile ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            rows[profile.isEmpty ? "default" : profile, default: []].append(item)
        }
        return rows.map { key, bucket in
            SessionGroup(
                key: "profile:" + key,
                title: key == "default" ? "預設" : key,
                isHead: false,
                items: bucket
            )
        }.sorted { newestDate(in: $0.items) > newestDate(in: $1.items) }
    }

    /// The status lanes.
    ///
    /// The desktop buckets the conversations by needs-input / working /
    /// unread / draft / idle. The phone has the four states it renders plus
    /// the open empty conversation it calls a draft; the needs-input bucket
    /// needs a waiting-for-answer state the phone has no source for, and the
    /// failed conversations get a lane of their own.
    static func statusGroups(from items: [SessionListItem], currentSessionID: String?) -> [SessionGroup] {
        var rows: [String: [SessionListItem]] = [:]
        for item in items {
            rows[statusKey(for: item, currentSessionID: currentSessionID), default: []].append(item)
        }
        let order = ["working", "unread", "draft", "failed", "idle"]
        let titles = [
            // The desktop's own wording for the sidebar's working bucket
            // (apps/desktop/src/i18n/zh-hant_chrome.ts:65). The app's
            // "執行中" names a running process (toolbar, background jobs,
            // subagents, terminal), which is a different thing.
            "working": "運作中",
            "unread": "未讀",
            "draft": "草稿",
            "failed": "失敗",
            "idle": "閒置",
        ]
        return order.compactMap { key -> SessionGroup? in
            guard let bucket = rows[key], !bucket.isEmpty else { return nil }
            return SessionGroup(
                key: "status:" + key,
                title: titles[key] ?? key,
                isHead: false,
                items: bucket
            )
        }
    }

    /// Which lane a conversation belongs to.
    private static func statusKey(for item: SessionListItem, currentSessionID: String?) -> String {
        switch item.status {
        case .busy: return "working"
        case .attention: return "unread"
        case .error: return "failed"
        case .idle:
            // The desktop's draft is the conversation that is open but has
            // never been sent to (store/session-states.ts, `$draftSessionIds`),
            // and it is the weakest of the states: whatever happens next
            // speaks over it. A listed conversation with no messages is idle,
            // not a draft.
            if let currentSessionID, item.session.id == currentSessionID,
               (item.session.messageCount ?? 0) == 0 {
                return "draft"
            }
            return "idle"
        }
    }

    /// The key of the lane for the conversations that belong to no project.
    private static let noProjectKey = "__no_project__"
}
