import Foundation
import Observation
import SwiftUI

// MARK: - Gateway answers

/// The project tree the gateway builds.
///
/// The desktop's sidebar renders three levels: a project, the folders
/// (repositories) under it, and the lanes (a branch checkout or a linked
/// worktree) under each folder
/// (apps/desktop/src/app/chat/sidebar/projects/workspace-groups.ts:50-100).
/// The gateway owns the whole structure
/// (`tui_gateway/project_tree.py::build_tree`), so the phone reads the same
/// shape the desktop reads instead of guessing folders on its own.
struct HermesProjectTreePayload: Decodable {
    /// Every project the tree carries.
    var projects: [HermesProjectTreeProject]?
    /// The project the gateway considers active (`active_id`).
    var activeID: String?
    /// Every conversation id a project claimed (`scoped_session_ids`).
    var scopedSessionIds: [String]?
}

/// One project of the tree.
///
/// The wire shape comes from `tui_gateway/project_tree.py::_project_node`;
/// the desktop reads the same fields as its `SidebarProjectTree`
/// (workspace-groups.ts:62-100).
struct HermesProjectTreeProject: Decodable, Hashable {
    /// The project's own id: `p_<hash>` for a stored project, the
    /// repository root for an auto project, `__no_project__` for the bucket
    /// holding every conversation no project claimed.
    var id: String
    /// The name the reader sees.
    var label: String
    /// The project's main folder.
    var path: String?
    var color: String?
    var icon: String?
    /// A repository promoted on its own, not a stored project.
    var isAuto: Bool?
    /// The synthetic bucket holding every conversation no project claimed.
    var isNoProject: Bool?
    /// How many conversations the project holds.
    var sessionCount: Int?
    /// The newest activity stamp in the project (epoch seconds).
    var lastActive: Double?
    var totalTokens: Int?
    /// The spend over the same conversations `sessionCount` counts.
    var totalCostUSD: Double?
    /// The folders (repositories) under this project.
    var repos: [HermesProjectTreeRepo]?
    /// The few most recent conversations, as a preview.
    var previewSessions: [SessionInfo]?
    /// Every conversation id the project claimed — the authoritative owner
    /// set the desktop's live overlay keys on.
    var sessionIds: [String]?

    enum CodingKeys: String, CodingKey {
        case id, label, path, color, icon
        case isAuto, isNoProject
        case sessionCount, lastActive, totalTokens
        case totalCostUSD = "totalCostUsd"
        case repos, previewSessions, sessionIds
    }
}

/// One folder (repository) of a project.
///
/// The wire shape comes from `tui_gateway/project_tree.py::_repo_node`. A
/// declared project folder always shows up here, even with no conversation in
/// it (`_seed_folder_repos`), which is why the phone can show a folder that
/// holds nothing yet.
struct HermesProjectTreeRepo: Decodable, Hashable {
    /// The repository root, which is also the folder's identity.
    var id: String
    /// The folder's own name.
    var label: String
    var path: String?
    /// The lanes under this folder.
    var groups: [HermesProjectTreeLane]?
    var sessionCount: Int?
}

/// One lane: a branch checkout of a repository, or a linked worktree.
///
/// The wire shape comes from `tui_gateway/project_tree.py::_placement`. The
/// lane id is the identity the desktop persists its open/closed state under
/// (workspace-groups.ts:194): a branch checkout is
/// `<repoRoot>::branch::<branch>`, a linked worktree is its own path, and
/// the board's task worktrees collapse into `<repoRoot>::kanban`.
struct HermesProjectTreeLane: Decodable, Hashable {
    var id: String
    /// The branch name, or the worktree's directory name.
    var label: String
    /// The folder this lane lives in.
    var path: String?
    /// The repository's own checkout.
    var isMain: Bool?
    /// The board's task worktrees, collapsed into one lane.
    var isKanban: Bool?
    /// False only for a plain folder that is not a repository at all; such a
    /// lane must never be switched to a branch.
    var isGit: Bool?
    /// The conversations in this lane.
    var sessions: [SessionInfo]?
    /// How many conversations the lane holds in total.
    var sessionCount: Int?
}

// MARK: - Paths

/// The path comparisons the tree needs.
///
/// The desktop compares paths segment by segment, folds case on Windows and
/// normalizes to NFC, so the same folder reaches it in two spellings
/// (workspace-groups.ts:107-160). The phone does the same, or a folder with
/// an accented name would render empty.
enum ProjectTreePath {
    /// The path's segments, ignoring trailing separators.
    static func segments(_ path: String) -> [String] {
        path
            .split(whereSeparator: { $0 == "/" || $0 == "\\" })
            .map(String.init)
    }

    /// Whether the path is spelled the Windows way (drive letter, UNC, or a
    /// backslash-rooted path). Such a path compares case-insensitively.
    static func isWindowsPath(_ path: String) -> Bool {
        if path.range(of: "^[A-Za-z]:[/\\]", options: .regularExpression) != nil { return true }
        return path.hasPrefix("\\") || path.hasPrefix("//")
    }

    /// The segments used for identity comparison.
    static func comparisonSegments(_ path: String) -> [String] {
        let normalized = segments(path).map { $0.precomposedStringWithCanonicalMapping }
        return isWindowsPath(path) ? normalized.map { $0.lowercased() } : normalized
    }

    /// The canonical key two spellings of one folder share.
    static func pathKey(_ path: String?) -> String {
        comparisonSegments(path ?? "").joined(separator: "/")
    }

    /// Whether `target` is `folder` itself or sits under it.
    static func isUnder(_ folder: String, _ target: String) -> Bool {
        let f = comparisonSegments(folder)
        let t = comparisonSegments(target)
        guard !f.isEmpty, f.count <= t.count else { return false }
        return f.enumerated().allSatisfy { $0.element == t[$0.offset] }
    }

    /// The last segment of a path.
    static func baseName(_ path: String) -> String {
        segments(path).last ?? ""
    }

    /// The `.worktrees` directory of a board task worktree, else nil.
    ///
    /// Only the task worktrees (`t_…`) collapse into one lane; a folder the
    /// user named keeps its own lane
    /// (workspace-groups.ts:196-199).
    static func kanbanWorktreeDir(_ path: String) -> String? {
        guard let match = firstMatch(
            pattern: "^(.*[/\\]\\.worktrees)[/\\]t_[0-9a-f]+[/\\]?$",
            in: path
        ) else { return nil }
        return match.groups[0]
    }

    /// The `.worktrees/<name>` parts of a path, if it is one.
    ///
    /// The desktop reads the same three parts out of a conversation's folder
    /// (workspace-groups.ts:713-724): the worktree's own folder, the
    /// `.worktrees` directory above it, and the name under it. The parts
    /// keep the path's own spelling, because a worktree's lane id IS its
    /// folder.
    static func worktreeParts(of path: String) -> (root: String, worktreesDir: String, slug: String)? {
        guard let match = firstMatch(
            pattern: "^(.*[/\\]\\.worktrees)[/\\]([^/\\]+)",
            in: path
        ) else { return nil }
        return (
            match.whole,
            match.groups[0],
            match.groups[1]
        )
    }

    /// The first match of a pattern, with each group's text.
    private static func firstMatch(
        pattern: String,
        in text: String
    ) -> (whole: String, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(
            in: text,
            range: NSRange(location: 0, length: ns.length)
        ) else { return nil }
        let whole = match.range(at: 0).location == NSNotFound
            ? ""
            : ns.substring(with: match.range(at: 0))
        var groups: [String] = []
        for index in 1..<match.numberOfRanges {
            groups.append(
                match.range(at: index).location == NSNotFound
                    ? ""
                    : ns.substring(with: match.range(at: index))
            )
        }
        return (whole, groups)
    }
}

// MARK: - The tree the phone shows

/// One project of the tree, with the folders under it.
struct ProjectTreeSection: Identifiable, Hashable {
    var id: String { project.id }
    var project: HermesProjectTreeProject
    var folders: [ProjectTreeFolder]
    /// The conversations the tree placed in this project's folders.
    var sessions: [SessionInfo]
    /// The name the reader sees.
    var title: String { project.label }
}

/// One folder (repository) of a project, with its lanes.
struct ProjectTreeFolder: Identifiable, Hashable {
    var id: String { repo.id }
    var repo: HermesProjectTreeRepo
    var lanes: [ProjectTreeLane]
    /// The folder's own name.
    var title: String { repo.label }
    /// The folder on disk.
    var path: String { repo.path ?? repo.id }
}

/// One lane, with the conversations the phone placed in it.
struct ProjectTreeLane: Identifiable, Hashable {
    var id: String { lane.id }
    var lane: HermesProjectTreeLane
    var sessions: [SessionInfo]
    /// Whether the lane is the repository's primary checkout.
    ///
    /// The gateway does not send this: the desktop computes it while folding
    /// the worktrees git knows about (workspace-groups.ts:280-330).
    var isHome: Bool = false

    /// The lane's name, as the reader sees it.
    var label: String { lane.label }
    /// The lane's folder on disk.
    var path: String? { lane.path }
    /// Whether the lane is the repository's own checkout.
    var isMain: Bool { lane.isMain == true }
    /// Whether the lane folds the board's task worktrees.
    var isKanban: Bool { lane.isKanban == true }
    /// Whether the lane belongs to a repository at all.
    var isGit: Bool { lane.isGit != false }
    /// How many conversations the lane holds.
    var count: Int { sessions.count }
}

// MARK: - Building the tree

/// Turns the gateway's tree into the tree the phone shows.
///
/// The desktop keeps this apart from the rendering on purpose
/// (workspace-groups.ts:244-406): the lanes the gateway sent are the
/// structure, and a live `git worktree list` only adds the lanes git knows
/// about but no conversation has reached yet.
enum ProjectTreeBuilder {
    /// The lane id of a branch checkout.
    static func branchLaneID(repoRoot: String, branch: String?) -> String {
        let name = (branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(repoRoot)::branch::\(name)"
    }

    /// The lane id of the board's task worktrees.
    static func kanbanLaneID(repoRoot: String) -> String {
        "\(repoRoot)::kanban"
    }

    /// The lane a conversation belongs to inside a repository.
    ///
    /// The desktop places a live conversation the same way
    /// (workspace-groups.ts:706-737): a conversation under the repository's
    /// `.worktrees/<name>` folder sits in that worktree's lane, a board task
    /// worktree folds into the board lane, and everything else sits in the
    /// branch lane of the branch it recorded.
    static func lane(for session: SessionInfo, repoRoot: String) -> HermesProjectTreeLane? {
        let cwd = (session.cwd ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let persisted = (session.gitRepoRoot ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionPath: String
        if !cwd.isEmpty {
            sessionPath = cwd
        } else if !persisted.isEmpty, ProjectTreePath.pathKey(persisted) == ProjectTreePath.pathKey(repoRoot) {
            sessionPath = persisted
        } else {
            return nil
        }
        guard ProjectTreePath.isUnder(repoRoot, sessionPath) else { return nil }

        if let parts = ProjectTreePath.worktreeParts(of: sessionPath) {
            if parts.slug.range(of: "^t_[0-9a-f]+$", options: .regularExpression) != nil {
                return HermesProjectTreeLane(
                    id: kanbanLaneID(repoRoot: repoRoot),
                    label: "kanban",
                    path: parts.worktreesDir,
                    isMain: false,
                    isKanban: true,
                    isGit: true,
                    sessions: [],
                    sessionCount: nil
                )
            }
            return HermesProjectTreeLane(
                id: parts.root,
                label: parts.slug,
                path: parts.root,
                isMain: false,
                isKanban: false,
                isGit: true,
                sessions: [],
                sessionCount: nil
            )
        }

        let branch = (session.gitBranch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = branch.isEmpty ? "main" : branch
        return HermesProjectTreeLane(
            id: branchLaneID(repoRoot: repoRoot, branch: name),
            label: name,
            path: repoRoot,
            isMain: true,
            isKanban: false,
            isGit: true,
            sessions: [],
            sessionCount: nil
        )
    }

    /// Folds the worktrees git knows about into the lanes the gateway sent.
    ///
    /// The desktop's enhancer (workspace-groups.ts:244-406) does four things:
    /// the repository's own checkout becomes one home lane named after the
    /// branch it is really on, a linked worktree is renamed after the branch
    /// it has checked out, a worktree no lane mentions yet is added as an
    /// empty lane, and the board's task worktrees are left to the board lane.
    static func merge(
        worktrees: [GitWorktree],
        into lanes: [HermesProjectTreeLane],
        repoID: String,
        repoPath: String?
    ) -> [ProjectTreeLane] {
        var liveBranchByPath: [String: String] = [:]
        var livePathByBranch: [String: String] = [:]
        for worktree in worktrees {
            let path = worktree.path.trimmingCharacters(in: .whitespacesAndNewlines)
            let branch = (worktree.branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, !branch.isEmpty, worktree.detached != true else { continue }
            liveBranchByPath[ProjectTreePath.pathKey(path)] = branch
            livePathByBranch[branch.lowercased()] = path
        }

        let mainWorktree = worktrees.first { $0.isMain == true }
        let homeBranch: String = {
            guard let mainWorktree, mainWorktree.detached != true else { return "" }
            let branch = (mainWorktree.branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return branch.isEmpty ? "main" : branch
        }()

        var reconciled: [ProjectTreeLane] = []
        for lane in lanes where lane.isMain != true {
            let key = ProjectTreePath.pathKey(lane.path)
            if let branch = liveBranchByPath[key], branch != lane.label {
                var renamed = lane
                renamed.label = branch
                reconciled.append(ProjectTreeLane(lane: renamed, sessions: lane.sessions ?? []))
                continue
            }
            if let livePath = livePathByBranch[lane.label.lowercased()],
               ProjectTreePath.pathKey(livePath) != key {
                var reanchored = lane
                reanchored.id = livePath
                reanchored.path = livePath
                reconciled.append(ProjectTreeLane(lane: reanchored, sessions: lane.sessions ?? []))
                continue
            }
            reconciled.append(ProjectTreeLane(lane: lane, sessions: lane.sessions ?? []))
        }

        let mainLanes = lanes.filter { $0.isMain == true }
        if !homeBranch.isEmpty {
            let home = HermesProjectTreeLane(
                id: branchLaneID(repoRoot: repoID, branch: homeBranch),
                label: homeBranch,
                path: repoPath,
                isMain: true,
                isKanban: false,
                isGit: true,
                sessions: [],
                sessionCount: nil
            )
            reconciled.append(ProjectTreeLane(lane: home, sessions: [], isHome: true))
        } else {
            reconciled.append(contentsOf: mainLanes.map { ProjectTreeLane(lane: $0, sessions: $0.sessions ?? []) })
        }

        var merged: [ProjectTreeLane] = []
        var byPath: [String: Int] = [:]
        for lane in reconciled {
            let key = lane.isMain ? "" : ProjectTreePath.pathKey(lane.path)
            if !key.isEmpty, let index = byPath[key] {
                if lane.sessions.count > merged[index].sessions.count {
                    merged[index] = lane
                }
                continue
            }
            if !key.isEmpty { byPath[key] = merged.count }
            merged.append(lane)
        }

        var seenIDs = Set(merged.map(\.id))
        var seenPaths = Set(merged.compactMap { $0.path }.map { ProjectTreePath.pathKey($0) })
        var seenLabels = Set(merged.map { $0.label.lowercased() })
        for worktree in worktrees {
            let path = worktree.path.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { continue }
            if worktree.isMain == true, !homeBranch.isEmpty { continue }
            if worktree.isMain != true, ProjectTreePath.kanbanWorktreeDir(path) != nil { continue }
            let branch = (worktree.branch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let label = branch.isEmpty ? ProjectTreePath.baseName(path) : branch
            guard !label.isEmpty else { continue }
            let id = worktree.isMain == true ? branchLaneID(repoRoot: repoID, branch: label) : path
            let lower = label.lowercased()
            if seenIDs.contains(id) || seenLabels.contains(lower) { continue }
            if worktree.isMain != true, seenPaths.contains(ProjectTreePath.pathKey(path)) { continue }
            merged.append(ProjectTreeLane(
                lane: HermesProjectTreeLane(
                    id: id,
                    label: label,
                    path: path,
                    isMain: worktree.isMain == true,
                    isKanban: false,
                    isGit: true,
                    sessions: [],
                    sessionCount: nil
                ),
                sessions: []
            ))
            seenIDs.insert(id)
            seenPaths.insert(ProjectTreePath.pathKey(path))
            seenLabels.insert(lower)
        }

        return sort(merged)
    }

    /// The lane order the desktop shows.
    ///
    /// The repository's own checkout comes first, then the trunk branches,
    /// then the other branches and worktrees, and the board lane last
    /// (workspace-groups.ts:213-232).
    static func sort(_ lanes: [ProjectTreeLane]) -> [ProjectTreeLane] {
        let trunk: Set<String> = ["main", "master", "trunk", "develop"]
        func rank(_ lane: ProjectTreeLane) -> Int {
            if lane.isHome { return 0 }
            if lane.isMain, trunk.contains(lane.label.lowercased()) { return 1 }
            if lane.isKanban { return 3 }
            return 2
        }
        func activity(_ lane: ProjectTreeLane) -> Date {
            lane.sessions.compactMap { $0.lastActive ?? $0.startedAt }.max() ?? .distantPast
        }
        return lanes.sorted { a, b in
            let byRank = rank(a) - rank(b)
            if byRank != 0 { return byRank < 0 }
            let aTime = activity(a)
            let bTime = activity(b)
            if aTime != bTime { return bTime > aTime }
            return a.label.compare(b.label, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedAscending
        }
    }

    /// Puts a conversation into the lane it belongs to.
    ///
    /// The desktop joins the worktree lane that holds the conversation's own
    /// folder first, and only then falls back to the lane its branch names
    /// (workspace-groups.ts:884-937). A conversation that fits no lane starts
    /// one, so a folder the tree never heard of still shows up.
    @discardableResult
    static func place(
        _ session: SessionInfo,
        in lanes: inout [ProjectTreeLane],
        repoRoot: String
    ) -> Bool {
        let path = (session.cwd ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var target: Int?
        if !path.isEmpty {
            var bestLength = -1
            for (index, lane) in lanes.enumerated() {
                guard let lanePath = lane.path, !lanePath.isEmpty else { continue }
                if ProjectTreePath.pathKey(lanePath) == ProjectTreePath.pathKey(repoRoot) { continue }
                guard ProjectTreePath.isUnder(lanePath, path) else { continue }
                let length = ProjectTreePath.segments(lanePath).count
                if length > bestLength {
                    bestLength = length
                    target = index
                }
            }
        }

        if target == nil, let computed = lane(for: session, repoRoot: repoRoot) {
            if let index = lanes.firstIndex(where: { $0.id == computed.id }) {
                target = index
            } else if let computedPath = computed.path,
                      let index = lanes.firstIndex(where: {
                          guard let other = $0.path else { return false }
                          return ProjectTreePath.pathKey(other) == ProjectTreePath.pathKey(computedPath)
                      }) {
                target = index
            } else {
                lanes.append(ProjectTreeLane(lane: computed, sessions: []))
                target = lanes.count - 1
            }
        }

        guard let index = target else { return false }
        var sessions = lanes[index].sessions
        sessions.removeAll { $0.id == session.id }
        sessions.insert(session, at: 0)
        lanes[index].sessions = sessions
        return true
    }
}

// MARK: - The tree the grouping reads

/// The project tree, flattened into what the grouping function needs.
///
/// The desktop's project grouping reads the tree the gateway built
/// (workspace-groups.ts:62-100); the phone's grouping reads this snapshot,
/// which carries the same three levels: a project, its folders, and the
/// lanes (branch checkouts and worktrees) under each folder.
struct ProjectTreeSnapshot {
    /// The projects, in the order the reader sees them.
    var sections: [ProjectTreeSection]
    /// The project the gateway considers active.
    var activeProjectID: String?

    /// The project a conversation belongs to.
    ///
    /// The desktop's rule (workspace-groups.ts:433-520): the gateway's own
    /// owner set wins, then the project's recorded membership, and only then
    /// the folder the conversation's own path sits in.
    func projectID(for session: SessionInfo) -> String? {
        for section in sections {
            if section.project.sessionIds?.contains(session.id) == true {
                return section.project.id
            }
            if section.project.previewSessions?.contains(where: { $0.id == session.id }) == true {
                return section.project.id
            }
        }
        if let projectID = session.projectKey { return projectID }
        for section in sections {
            for folder in section.folders {
                let path = (session.cwd ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !path.isEmpty, ProjectTreePath.isUnder(folder.path, path) {
                    return section.project.id
                }
            }
        }
        return nil
    }

    /// The lanes a conversation belongs to, in the order the reader sees them.
    func lanes(for session: SessionInfo) -> [ProjectTreeLane] {
        for section in sections {
            for folder in section.folders {
                let placed = folder.lanes.filter { lane in
                    lane.sessions.contains { $0.id == session.id }
                }
                if !placed.isEmpty { return placed }
            }
        }
        return []
    }
}

// MARK: - Store

/// The project tree the phone shows.
///
/// The desktop keeps the tree in its sidebar store
/// (apps/desktop/src/store/projects.ts:548-647) and refreshes it from the
/// gateway. The phone reads the same tree from the same route the desktop's
/// all-profiles sidebar uses
/// (`GET /api/profiles/projects/tree`, hermes_cli/web_routers/profiles.py:681),
/// and probes each folder's worktrees the way the desktop does
/// (workspace-groups.ts:130-180).
@MainActor
@Observable
final class SessionProjectTreeStore {
    /// The projects, folders and lanes the phone shows.
    private(set) var sections: [ProjectTreeSection] = []
    /// Whether the tree is on its way.
    private(set) var isLoading = false
    /// Why the tree could not be read.
    private(set) var errorMessage: String?
    /// The project the gateway considers active.
    private(set) var activeProjectID: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false
    /// The worktrees each folder reported, so a folder is not asked twice.
    @ObservationIgnored private var worktreeCache: [String: [GitWorktree]] = [:]

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Reads the tree and puts the conversations into their lanes.
    ///
    /// `previewLimit` follows the desktop's `projectTreePreviewLimit`
    /// (store/projects.ts:472): three conversations per project, or the whole
    /// window when the reader asked for every conversation.
    func load(sessions: [SessionInfo], previewLimit: Int) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let payload = try await client.projectTree(previewLimit: previewLimit)
            activeProjectID = payload.activeID
            worktreeCache = [:]
            sections = await build(payload: payload, sessions: sessions)
        } catch {
            sections = []
            errorMessage = SessionProjectTreeStore.message(for: error)
        }
    }

    /// Reads one folder's worktrees, so a worktree without a conversation
    /// still shows up.
    func worktrees(for path: String) async -> [GitWorktree] {
        if let cached = worktreeCache[path] { return cached }
        guard !path.isEmpty else { return [] }
        let found = (try? await client.gitWorktrees(path: path)) ?? []
        worktreeCache[path] = found
        return found
    }

    /// Forgets the cached worktrees, so a tree that was just changed is read
    /// again.
    func invalidateWorktrees() {
        worktreeCache = [:]
    }

    private func build(payload: HermesProjectTreePayload, sessions: [SessionInfo]) async -> [ProjectTreeSection] {
        // The gateway's own owner set: every conversation id a project
        // claimed. The desktop keys its live overlay on it
        // (workspace-groups.ts:600-618).
        var owners: [String: String] = [:]
        for project in payload.projects ?? [] {
            for id in project.sessionIds ?? [] {
                owners[id] = project.id
            }
            for session in project.previewSessions ?? [] {
                owners[session.id] = project.id
            }
        }

        var sections: [ProjectTreeSection] = []
        for project in payload.projects ?? [] {
            var placed: [SessionInfo] = []
            var folders: [ProjectTreeFolder] = []
            for repo in project.repos ?? [] {
                let path = repo.path ?? repo.id
                let worktrees = await worktrees(for: path)
                var lanes = ProjectTreeBuilder.merge(
                    worktrees: worktrees,
                    into: repo.groups ?? [],
                    repoID: repo.id,
                    repoPath: path
                )
                for session in sessions {
                    // The gateway's owner set decides first; a conversation
                    // the tree has not seen yet falls back to the folder it
                    // sits in (the desktop's longest-folder match,
                    // project_tree.py::_project_for_session).
                    let owner = owners[session.id]
                    let owned = owner == project.id
                        || (owner == nil && ProjectTreePath.isUnder(path, session.cwd ?? ""))
                    guard owned else { continue }
                    if ProjectTreeBuilder.place(session, in: &lanes, repoRoot: path) {
                        placed.append(session)
                    }
                }
                folders.append(ProjectTreeFolder(repo: repo, lanes: lanes))
            }
            sections.append(ProjectTreeSection(project: project, folders: folders, sessions: placed))
        }
        return sections
    }

    /// The message a failed read shows.
    ///
    /// A gateway without the tree route answers 404, and the desktop names
    /// that case itself (worktreeStaleBackend).
    static func message(for error: Error) -> String {
        if HermesError.isMissingFeature(error) {
            return "這個後端版本沒有專案樹，請更新 Hermes 後端。"
        }
        return (error as? LocalizedError)?.errorDescription ?? "無法讀取專案樹。"
    }
}

// MARK: - The tree on screen

/// One row of the tree: a lane with the conversations under it.
struct ProjectTreeNodeView: View {
    /// The lane this row shows.
    let lane: ProjectTreeLane
    /// Whether the row's conversations are on screen.
    let isExpanded: Bool
    /// Whether the row can be opened.
    ///
    /// A lane whose conversations are drawn elsewhere has no arrow to tap.
    var canExpand: Bool = true
    /// The reader taps the row.
    let onToggle: () -> Void

    var body: some View {
        if canExpand {
            Button(action: onToggle) { row }
                .buttonStyle(.plain)
        } else {
            row
        }
    }

    /// The row itself.
    private var row: some View {
        HStack(spacing: Metrics.space2) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(lane.label)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let path = lane.path, !path.isEmpty {
                    Text(path)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if lane.count > 0 {
                Text("\(lane.count)")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            if canExpand {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .contentShape(Rectangle())
    }

    /// The mark in front of the lane.
    ///
    /// The desktop draws a home mark for the repository's own checkout, a
    /// checklist for the board lane and a branch mark otherwise
    /// (workspace-group.tsx:117-123).
    private var icon: String {
        if lane.isKanban { return "checklist" }
        if lane.isHome { return "house.fill" }
        return "arrow.triangle.branch"
    }
}

/// The three states the tree can be in.
struct ProjectTreeStateView: View {
    let isLoading: Bool
    let errorMessage: String?
    let isEmpty: Bool

    var body: some View {
        if isLoading {
            ProgressView("正在載入專案樹…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            InlineBanner(
                kind: .error,
                title: "無法載入專案樹",
                message: errorMessage
            )
            .padding(Metrics.space4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if isEmpty {
            EmptyStateView(
                systemImage: "folder",
                title: "沒有專案",
                message: "這個專案裡還沒有任何對話，或者專案樹還沒有記錄。"
            )
        }
    }
}

// MARK: - The tree route

extension HermesClient {
    /// The gateway's project tree.
    ///
    /// The desktop reads the same tree from `projects.tree` over its
    /// gateway socket (store/projects.ts:616) and from this route when it
    /// draws the all-profiles sidebar (store/projects.ts:676). The phone has
    /// no second socket for a new method, so it reads this route, which the
    /// gateway builds with the same builder
    /// (`tui_gateway/project_tree.py::build_tree`).
    func projectTree(previewLimit: Int) async throws -> HermesProjectTreePayload {
        try await get(
            "/api/profiles/projects/tree",
            query: [URLQueryItem(name: "preview_limit", value: String(previewLimit))]
        )
    }
}
