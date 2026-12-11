import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - Row status

/// The one mark a session row carries.
///
/// The desktop resolves this from live runtime atoms (a running turn, a
/// pending approval). A phone only has what the gateway reports on the session
/// row itself, so the state is derived from the three things that row carries:
/// whether the agent is still working on it, whether it owes the user a look,
/// and how many times the phone has failed to act on it.
enum SessionStatus: String, CaseIterable, Identifiable {
    case idle
    case busy
    case error
    case attention

    var id: String { rawValue }

    var label: String {
        switch self {
        case .idle: return "閒置"
        case .busy: return "執行中"
        case .error: return "發生錯誤"
        case .attention: return "需要關注"
        }
    }

    var tint: Color {
        switch self {
        case .idle: return Palette.textQuaternary
        case .busy: return Primitive.blue
        case .error: return Palette.danger
        case .attention: return Palette.warning
        }
    }

    var isPulsing: Bool { self == .busy }

    init(session: SessionInfo, failureStreak: Int) {
        if failureStreak > 0 {
            self = .error
        } else if session.isActive == true {
            self = .busy
        } else if session.unread == true || SessionFinishedUnreadStore.shared.isMarked(session) {
            // The gateway's watermark and the phone's own background marker
            // say the same thing to the reader: something here has not been
            // looked at yet.
            self = .attention
        } else {
            self = .idle
        }
    }
}

// MARK: - Dates

/// The calendar ranges the desktop divides its session list into.
///
/// Ported from the desktop's `lib/time.ts` (`SessionBucketKind`). The order
/// is the order the desktop's dividers appear in: today → yesterday → this
/// week → last week → this month → a month of this year → a month of an
/// earlier year.
enum SessionDateBucket: String, CaseIterable, Hashable, Identifiable {
    case today
    case yesterday
    case thisWeek
    case lastWeek
    case thisMonth
    case month
    case monthYear

    var id: String { rawValue }

    /// The desktop's fixed labels (its zh-Hant i18n strings). The two month
    /// buckets carry no fixed label — they are formatted out of the bucket's
    /// own date (see `SessionBucket.title`).
    var fixedLabel: String? {
        switch self {
        case .today: return "今天稍早"
        case .yesterday: return "昨天"
        case .thisWeek: return "本週"
        case .lastWeek: return "上週"
        case .thisMonth: return "本月"
        case .month: return nil
        case .monthYear: return nil
        }
    }

    /// Where this bucket sits in the list, oldest groups last.
    var order: Int {
        switch self {
        case .today: return 0
        case .yesterday: return 1
        case .thisWeek: return 2
        case .lastWeek: return 3
        case .thisMonth: return 4
        case .month: return 5
        case .monthYear: return 6
        }
    }
}

/// One dated group of sessions — the port of the desktop's `SessionBucket`.
///
/// `kind` says which range the group covers, `key` identifies it (a month's
/// key carries its year and its zero-based month, so two months never
/// collide) and `at` is the nominal day start the bucket was computed from,
/// which is what the month labels are formatted out of.
struct SessionBucket: Identifiable, Hashable {
    let kind: SessionDateBucket
    let key: String
    let at: Date

    var id: String { key }

    /// The divider label, in the desktop's words.
    var title: String {
        switch kind {
        case .month: return SessionBuckets.monthLabel(at: at)
        case .monthYear: return SessionBuckets.monthYearLabel(at: at)
        default: return kind.fixedLabel ?? ""
        }
    }
}

enum SessionClock {
    /// The calendar bucket a session belongs to.
    ///
    /// A session with no timestamp at all lands on the epoch, the same
    /// fallback the desktop uses (`last_active || started_at || 0`), so it
    /// ends up in the oldest group rather than in a group of its own.
    static func bucket(for date: Date?, now: Date = Date()) -> SessionBucket {
        let raw = SessionBuckets.bucket(for: date ?? Date(timeIntervalSince1970: 0), now: now)
        return SessionBucket(
            kind: SessionDateBucket(rawValue: raw.kind) ?? .monthYear,
            key: raw.key,
            at: raw.at
        )
    }

    /// The desktop's "2h" / "Yesterday", in the phone's words.
    ///
    /// The age reads on its own now: the coarsest sensible unit, so an old
    /// conversation says "400 天" instead of "9600 小時".
    static func age(for date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        return SessionBuckets.formatAgo(from: date, now: now)
    }

    static func dayLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }

    static func timeLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func stamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 1)月\(parts.day ?? 1)日 \(timeLabel(date))"
    }
}

// MARK: - Numbers

enum SessionFormat {
    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return String(count)
    }

    static func cost(_ usd: Double) -> String {
        guard usd > 0 else { return "$0.00" }
        if usd < 0.01 { return String(format: "$%.4f", usd) }
        return String(format: "$%.2f", usd)
    }
}

// MARK: - Filters

/// The sidebar filter menu, reduced to what a phone can show as chips.
enum SessionListFilter: String, CaseIterable, Identifiable {
    case all
    case unread
    case pinned
    case busy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .unread: return "未讀"
        case .pinned: return "已置頂"
        case .busy: return "執行中"
        }
    }

    func apply(_ items: [SessionListItem]) -> [SessionListItem] {
        switch self {
        case .all: return items
        case .unread: return items.filter(\.isUnread)
        case .pinned: return items.filter(\.isPinned)
        case .busy: return items.filter { $0.status == .busy }
        }
    }
}

// MARK: - Ordering


extension SessionStatus {
    /// How loud the status is — the order the desktop ranks by
    /// (apps/desktop/src/store/session-dot-state.ts, `STATUS_RANK`): the
    /// loudest first.
    var rank: Int {
        switch self {
        case .attention: return 0
        case .busy: return 1
        case .error: return 2
        case .idle: return 3
        }
    }
}

// MARK: - Row model

/// One line of the session list, whether it came from the loaded session page
/// or from a search hit the page did not carry.
struct SessionListItem: Identifiable {
    let id: String
    let title: String
    let preview: String
    let model: String?
    let branch: String?
    let date: Date?
    let isPinned: Bool
    let isUnread: Bool
    let status: SessionStatus
    let session: SessionInfo

    init(session: SessionInfo, failureStreak: Int) {
        id = session.id
        title = session.displayTitle
        preview = (session.preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        model = session.model
        branch = session.gitBranch
        date = session.lastActive ?? session.startedAt
        isPinned = session.pinned == true
        // The unread mark has two sources, like the desktop's
        // (store/session-dot-state.ts:18-21): the gateway's watermark and
        // the phone's own background-finished marker.
        isUnread = session.unread == true || SessionFinishedUnreadStore.shared.isMarked(session)
        status = SessionStatus(session: session, failureStreak: failureStreak)
        self.session = session
    }
}

extension SessionListItem {
    /// A search hit that the loaded page does not carry still needs a row: the
    /// snippet the gateway returned stands in for the missing preview.
    init(result: SessionSearchResult, known: SessionInfo?, failureStreak: Int) {
        let info: SessionInfo
        if let known {
            info = known
        } else {
            info = SessionInfo(
                id: result.sessionID,
                title: result.title,
                preview: result.snippet,
                model: result.model,
                lastActive: result.lastActive,
                source: result.source
            )
        }
        self.init(session: info, failureStreak: failureStreak)
    }
}

/// A group of conversations and the divider above it.
///
/// The desktop draws one divider per group, whatever the grouping is: a
/// calendar range, a project, a profile or a status. The head of the date
/// grouping carries no divider at all.
struct SessionGroup: Identifiable {
    /// The group key, not its kind: two months of different years share a
    /// kind but never a key.
    let key: String
    /// The divider label.
    let title: String
    /// The newest run of conversations, which the desktop leaves untitled.
    let isHead: Bool
    let items: [SessionListItem]

    var id: String { key }
}

/// Puts the sessions under the desktop's calendar buckets.
///
/// The desktop interleaves its dividers with the rows while walking a
/// recency-ordered list; the phone collects the same buckets into groups
/// instead, so the order comes from the bucket itself.
enum SessionGrouping {
    static func groups(from items: [SessionListItem], now: Date = Date()) -> [SessionGroup] {
        var buckets: [String: SessionBucket] = [:]
        var rows: [String: [SessionListItem]] = [:]
        // The group itself carries no calendar kind (a project or a status
        // group has none), so the calendar order is remembered here.
        var kindOrder: [String: Int] = [:]

        // The newest run of conversations carries no title: the desktop
        // leaves the most recent handful untitled
        // (apps/desktop/src/lib/session-date-groups.ts, `headRunCutoffMs`).
        let cutoff = SessionBuckets.headRunCutoff(
            times: items.compactMap(\.date),
            now: now
        )
        var head: [SessionListItem] = []

        for item in items {
            if let date = item.date, date >= cutoff {
                head.append(item)
                continue
            }
            let bucket = SessionClock.bucket(for: item.date, now: now)
            buckets[bucket.key] = bucket
            kindOrder[bucket.key] = bucket.kind.order
            rows[bucket.key, default: []].append(item)
        }

        var groups: [SessionGroup] = []
        if !head.isEmpty {
            // The head keeps the bucket of its newest conversation, but no
            // title: the desktop draws no divider above it.
            let newest = head.compactMap(\.date).max() ?? now
            let headBucket = SessionClock.bucket(for: newest, now: now)
            groups.append(SessionGroup(key: "__recent__", title: headBucket.title, isHead: true, items: head))
        }

        groups += buckets.values
            .compactMap { bucket in
                guard let items = rows[bucket.key], !items.isEmpty else { return nil }
                return SessionGroup(key: bucket.key, title: bucket.title, isHead: false, items: items)
            }
            .sorted { lhs, rhs in
                let left = kindOrder[lhs.key] ?? 0
                let right = kindOrder[rhs.key] ?? 0
                if left != right {
                    return left < right
                }
                // Same kind: the newer range first, so months read backwards
                // through the year.
                return newestDate(in: lhs.items) > newestDate(in: rhs.items)
            }

        // The first rendered group never carries a title: a divider only ever
        // separates two groups, so whatever comes first has no caption above
        // it (apps/desktop/src/lib/session-date-groups.ts, "never label the very
        // first rendered row"). When the untitled head exists it is that
        // group; when the head dissolved, the newest calendar group takes its
        // place.
        if let first = groups.first {
            groups[0] = SessionGroup(key: first.key, title: first.title, isHead: true, items: first.items)
        }

        return groups
    }

    static func newestDate(in items: [SessionListItem]) -> Date {
        items.compactMap(\.date).max() ?? .distantPast
    }
}

/// Which groups the reader has folded away.
///
/// The desktop keeps this in its sidebar store; the phone keeps it in
/// `UserDefaults`, one key per group under a `list-group:` prefix, so a
/// group folded away stays folded away after a relaunch.
@Observable
final class SessionGroupCollapse {
    /// The store both screens share, so folding a group away in the chat
    /// drawer folds it away in the session list too.
    static let shared = SessionGroupCollapse()

    private static let prefix = "list-group:"
    private let defaults: UserDefaults
    private(set) var collapsed: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        collapsed = Set(
            defaults.dictionaryRepresentation().keys.compactMap { key in
                guard key.hasPrefix(Self.prefix), defaults.bool(forKey: key) else { return nil }
                return String(key.dropFirst(Self.prefix.count))
            }
        )
    }

    func isCollapsed(_ key: String) -> Bool {
        collapsed.contains(key)
    }

    /// Fold every group away at once.
    ///
    /// The desktop offers this in its filter menu
    /// (apps/desktop/src/app/chat/sidebar/filter-menu.tsx). The phone needs it
    /// for the untitled head, which has no header of its own to tap.
    func collapseAll(_ keys: [String]) {
        for key in keys {
            collapsed.insert(key)
            defaults.set(true, forKey: Self.prefix + key)
        }
    }

    /// Open every group at once.
    func expandAll(_ keys: [String]) {
        for key in keys {
            collapsed.remove(key)
            defaults.set(false, forKey: Self.prefix + key)
        }
    }

    func toggle(_ key: String) {
        if collapsed.contains(key) {
            collapsed.remove(key)
            defaults.set(false, forKey: Self.prefix + key)
        } else {
            collapsed.insert(key)
            defaults.set(true, forKey: Self.prefix + key)
        }
    }
}

// MARK: - Group header

/// The desktop's date divider: a caption, a caret and a hairline that fills
/// the rest of the row.
///
/// The desktop only reveals the caret on hover; a phone has no hover, so the
/// caret is always there — otherwise nothing would say the row can be folded.
struct SessionGroupHeader: View {
    let label: String
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Metrics.space2) {
                Text(label)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textQuaternary)
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))

                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: Metrics.hairline)
                    .frame(maxWidth: .infinity)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(isExpanded ? "點一下收合" : "點一下展開")
    }
}

// MARK: - Row view

/// The session row: a status dot, the title, the last message and the marks
/// that make a row scannable without reading it.
struct SessionRowView: View {
    let item: SessionListItem
    var accent: Color = Primitive.blue
    var showsCheck: Bool = false
    /// The pull request this conversation opened, when it was recovered
    /// from the transcript.
    var pullRequest: SessionPullRequest? = nil
    /// The pull request with its state, when the gateway's git list answered.
    var pullRequestBadge: SessionPullRequestBadge? = nil

    /// The readouts this row carries.
    ///
    /// The desktop reads them from its sidebar store instead of from props,
    /// so one switch repaints every row at once
    /// (apps/desktop/src/app/chat/sidebar/session-row.tsx).
    private var fields: Set<SessionRowField> { SessionFilterStore.shared.rowFields }

    /// Whether the rows are the desktop's inbox-style cards.
    ///
    /// The desktop's sidebar has two row shapes: the one-line row (the
    /// shipped default) and the inbox-style card, which carries the workspace
    /// it belongs to and the last message under the title
    /// (apps/desktop/src/app/chat/sidebar/session-row.tsx:84-87). The card is
    /// the only shape with room for the preview, which is why the desktop
    /// does not offer the preview field while the rows are one-line
    /// (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:221-232).
    private var cardRows: Bool { SessionFilterStore.shared.cardRows }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(color: item.status.tint, isPulsing: item.status.isPulsing)
                .padding(.top, 7)
                .accessibilityLabel(item.status.label)

            VStack(alignment: .leading, spacing: 4) {
                if cardRows, let workspace = workspaceLabel {
                    // The card's header: the workspace this conversation
                    // belongs to (apps/desktop/src/app/chat/sidebar/session-row.tsx:276).
                    Text(workspace)
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.textTertiary)
                            .accessibilityLabel("已置頂")
                    }

                    if item.isUnread {
                        Circle()
                            .fill(accent)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("未讀")
                    }

                    Spacer(minLength: 4)

                    if showsCheck {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accent)
                            .accessibilityLabel("目前開啟中")
                    }

                    trailing
                }

                if cardRows, fields.contains(.preview), !item.preview.isEmpty {
                    Text(item.preview)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if item.model != nil || (item.branch?.isEmpty == false) {
                    HStack(spacing: 6) {
                        if let model = item.model, !model.isEmpty {
                            Text(model)
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                        }
                        if let branch = item.branch, !branch.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 9))
                                Text(branch)
                                    .font(Typo.monoSmall)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    /// The workspace the card's header names.
    ///
    /// The desktop's card header shows the project when it resolves, else the
    /// bare folder name, else a synthetic "Home"
    /// (apps/desktop/src/app/chat/sidebar/session-row.tsx:276). The phone's
    /// row does not know the project's name — the list already groups by
    /// project — so the folder the conversation ran in stands in for it.
    private var workspaceLabel: String? {
        guard let cwd = item.session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cwd.isEmpty else { return nil }
        let leaf = cwd.split(separator: "/").last.map(String.init) ?? cwd
        return leaf.isEmpty ? nil : leaf
    }

    /// The right-aligned slot the desktop fills with the chips and the figures.
    ///
    /// Everything the show menu puts after the title shares one slot, in
    /// reading order: the identity chips first, then the figures
    /// (apps/desktop/src/app/chat/sidebar/session-row.tsx).
    @ViewBuilder
    private var trailing: some View {
        HStack(spacing: 6) {
            if fields.contains(.profile), let profile = profileTag {
                HStack(spacing: 3) {
                    Image(systemName: "person")
                        .font(.system(size: 9))
                    Text(profile)
                        .font(Typo.micro)
                        .lineLimit(1)
                }
                .foregroundStyle(Palette.textTertiary)
                .accessibilityLabel("設定檔：\(profile)")
            }

            if let badge = pullRequestChip {
                HStack(spacing: 3) {
                    Image(systemName: badge.bucket.systemImage)
                        .font(.system(size: 9))
                    Text(badge.label)
                        .font(Typo.monoSmall)
                        .lineLimit(1)
                }
                .foregroundStyle(badge.bucket.tint)
                .accessibilityLabel("已開啟 pull request \(badge.label)")
            }

            if !figures.isEmpty {
                Text(figures.joined(separator: " · "))
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
    }

    /// The numbers the row shows: tokens, cost and the age, in that order.
    ///
    /// The desktop shares one slot between them, so several switched on read
    /// as one number rather than as a widening gutter.
    private var figures: [String] {
        var parts: [String] = []
        if fields.contains(.tokens) {
            let total = item.session.totalTokens
            if total > 0 {
                parts.append(SessionFormat.tokens(total))
            }
        }
        if fields.contains(.cost) {
            let cost = item.session.cost
            // Sub-cent spend rounds to "$0.00", which reads as a bug rather
            // than as a cheap conversation — below a cent the row says
            // nothing at all.
            if cost >= 0.01 {
                parts.append(SessionFormat.cost(cost))
            }
        }
        if fields.contains(.updated) {
            let age = SessionClock.age(for: item.date)
            if !age.isEmpty {
                parts.append(age)
            }
        }
        return parts
    }

    /// The profile the row names.
    ///
    /// The default profile has no mark worth spending a row slot on — a chip
    /// on every row that says "the normal one" is noise, so only named
    /// profiles are shown.
    private var profileTag: String? {
        guard item.session.isDefaultProfile != true else { return nil }
        let name = (item.session.profile ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.lowercased() != "default" else { return nil }
        return name
    }

    /// The pull request the row carries, when the field is switched on.
    private var pullRequestChip: SessionPullRequestBadge? {
        guard fields.contains(.pr) else { return nil }
        if let pullRequestBadge {
            return pullRequestBadge
        }
        guard let pullRequest else { return nil }
        // A pull request recovered from a transcript carries no state, so it
        // reads as unknown rather than as open.
        return SessionPullRequestBadge(
            number: pullRequest.number,
            url: pullRequest.url,
            bucket: .none,
            title: nil
        )
    }
}

// MARK: - Clipboard

enum SessionClipboard {
    @discardableResult
    static func copy(_ value: String) -> Bool {
        UIPasteboard.general.string = value
        return true
    }
}

// MARK: - Export payload

/// The JSON the desktop writes when a chat is exported, mirrored field for
/// field so a file exported from the phone opens the same way.
struct SessionExportPayload: Codable {
    var exportedAt: Date
    var sessionID: String
    var title: String?
    var session: SessionInfo
    var messageCount: Int
    var messages: [SessionMessage]
}

// MARK: - Share sheet

struct SessionShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Local store

/// The session screens' own state.
///
/// The shared store covers opening, pinning, archiving and deleting a
/// conversation. Renaming and exporting are not in it, and neither is the
/// failure streak the row's error dot reads — so those live here, next to a
/// client of our own that talks to the same gateway.
@MainActor
@Observable
final class SessionsStore {
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var failureStreaks: [String: Int] = [:]

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// How many times in a row the phone has failed to act on this session.
    /// The gateway does not report a streak of its own, so the count is what
    /// the phone actually saw.
    func failureStreak(for session: SessionInfo) -> Int {
        let recorded = failureStreaks[session.id] ?? 0
        let handoffFailed = session.handoffState == "failed" || session.handoffState == "error"
        return handoffFailed ? max(recorded, 1) : recorded
    }

    /// Reads one conversation straight from the gateway — the detail screen
    /// needs it for a session the loaded list does not carry.
    func session(id: String) async throws -> SessionInfo {
        try await client.session(id: id)
    }

    @discardableResult
    func rename(_ session: SessionInfo, to title: String) async -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.mutateSession(id: session.id, body: ["title": .string(trimmed)])
            failureStreaks[session.id] = nil
            errorMessage = nil
            return true
        } catch {
            recordFailure(session.id, error)
            return false
        }
    }

    /// Writes the conversation to a temporary JSON file and hands back its URL.
    func export(_ session: SessionInfo) async -> URL? {
        isWorking = true
        defer { isWorking = false }
        do {
            let detail = try await client.session(id: session.id)
            let transcript = try await client.sessionMessages(
                id: session.id,
                limit: 500,
                offset: 0,
                order: "oldest"
            )
            let messages = transcript.messages ?? []
            let payload = SessionExportPayload(
                exportedAt: Date(),
                sessionID: session.id,
                title: detail.title,
                session: detail,
                messageCount: messages.count,
                messages: messages
            )
            let data = try HermesCoding.encoder.encode(payload)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(Self.exportFilename(for: session))
            try data.write(to: url, options: .atomic)
            failureStreaks[session.id] = nil
            errorMessage = nil
            return url
        } catch {
            recordFailure(session.id, error)
            return nil
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private func recordFailure(_ id: String, _ error: Error) {
        failureStreaks[id] = (failureStreaks[id] ?? 0) + 1
        errorMessage = HermesStore.describe(error)
    }

    private static func exportFilename(for session: SessionInfo) -> String {
        let slug = session.displayTitle
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "-" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let idPart = String(session.id.prefix(8))
        return "\(slug.isEmpty ? "session" : slug)-\(idPart).json"
    }
}
