import Foundation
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

