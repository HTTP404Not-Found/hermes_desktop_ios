import Foundation
import SwiftUI

// MARK: - Open and closed nodes

/// Which nodes of the project tree the reader has folded away.
///
/// The desktop keeps this in its sidebar store
/// (apps/desktop/src/store/layout.ts, `$sidebarWorkspaceNodeOpen`) and the
/// phone keeps it in `UserDefaults`, one key per node under a
/// `tree-node:` prefix, so a folder that was folded away stays folded away
/// after a relaunch. An absent id follows the node's own default: a lane
/// with conversations in it opens, an empty one starts closed
/// (workspace-group.tsx:92-96).
@Observable
final class ProjectTreeNodeState {
    static let shared = ProjectTreeNodeState()

    private static let prefix = "tree-node:"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether a node is folded away.
    func isCollapsed(_ id: String, defaultCollapsed: Bool = false) -> Bool {
        let key = Self.prefix + id
        guard defaults.object(forKey: key) != nil else { return defaultCollapsed }
        return defaults.bool(forKey: key)
    }

    /// Folds a node away, or opens it.
    func toggle(_ id: String, defaultCollapsed: Bool = false) {
        defaults.set(!isCollapsed(id, defaultCollapsed: defaultCollapsed), forKey: Self.prefix + id)
    }
}

// MARK: - The tree

/// The project tree, with its folders and worktree lanes under each project.
///
/// The desktop's project overview draws the same three levels: a project, the
/// folders under it, and the lanes (a branch checkout or a linked worktree)
/// under each folder
/// (apps/desktop/src/app/chat/sidebar/projects/entered-content.tsx:120-160,
/// workspace-group.tsx:236-253).
struct ProjectTreeView: View {
    /// The projects the gateway's tree carries.
    let sections: [ProjectTreeSection]
    /// Whether the conversations under each lane are drawn.
    ///
    /// The desktop always draws them, but the phone's own conversation rows
    /// carry more (the unread mark, the meta columns, the swipe actions), so
    /// the tree can hand over the structure and leave the rows alone.
    var showsSessions: Bool = true
    /// Which nodes are folded away.
    @Bindable var nodeState: ProjectTreeNodeState = ProjectTreeNodeState.shared
    /// The reader starts a conversation in this folder.
    let onNewSession: (String) -> Void
    /// The reader switches the repository's own checkout to this branch.
    let onSwitchBranch: (String, String) -> Void
    /// The reader takes this worktree out of git.
    let onRemoveWorktree: (String, String) -> Void

    var body: some View {
        ForEach(sections) { section in
            ForEach(section.folders) { folder in
                folderRows(folder, in: section)
            }
        }
    }

    /// One folder's lanes.
    ///
    /// The desktop hides the folder header when a project has only one
    /// folder (entered-content.tsx:138-146): the breadcrumb already names
    /// the project, so a second header would say the same thing twice.
    @ViewBuilder
    private func folderRows(_ folder: ProjectTreeFolder, in section: ProjectTreeSection) -> some View {
        // The desktop names the folder only when the project holds more than
        // one (entered-content.tsx:138-146): with a single folder the
        // project's own name already says where the lanes are.
        if section.folders.count > 1 {
            folderHeader(folder)
        }
        ForEach(folder.lanes) { lane in
            laneRows(lane, in: folder)
        }
    }

    /// The folder's own row.
    @ViewBuilder
    private func folderHeader(_ folder: ProjectTreeFolder) -> some View {
        HStack(spacing: Metrics.space2) {
            Image(systemName: "folder")
                .font(.system(size: 11))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.title)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !folder.path.isEmpty {
                    Text(folder.path)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, Metrics.space4)
    }

    /// One lane and the conversations under it.
    @ViewBuilder
    private func laneRows(_ lane: ProjectTreeLane, in folder: ProjectTreeFolder) -> some View {
        let collapsed = nodeState.isCollapsed(lane.id, defaultCollapsed: lane.sessions.isEmpty)
        ProjectTreeNodeView(lane: lane, isExpanded: !collapsed, canExpand: showsSessions) {
            nodeState.toggle(lane.id, defaultCollapsed: lane.sessions.isEmpty)
        }
        .contextMenu {
            laneActions(lane, in: folder)
        }
        if !collapsed, showsSessions {
            ForEach(lane.sessions) { session in
                ProjectTreeSessionRow(session: session)
            }
        }
    }

    /// The actions a lane offers.
    ///
    /// The desktop's lane header carries a `+` (a new conversation in that
    /// lane) and a kebab menu with the worktree actions
    /// (workspace-header.tsx:137-200, workspace-group.tsx:179-198).
    @ViewBuilder
    private func laneActions(_ lane: ProjectTreeLane, in folder: ProjectTreeFolder) -> some View {
        if let path = lane.path, !path.isEmpty {
            Button {
                onNewSession(path)
            } label: {
                Label("在此資料夾開新對話", systemImage: "bubble.left.and.bubble.right")
            }
        }
        // Only a repository's own checkout carries a branch to switch to
        // (workspace-group.tsx:52-63), and a plain folder that is not a
        // repository has none at all.
        if lane.isMain, lane.isGit, let path = lane.path, !path.isEmpty {
            Button {
                onSwitchBranch(path, lane.label)
            } label: {
                Label("切換分支", systemImage: "arrow.triangle.branch")
            }
        }
        // A linked worktree can be taken out of git; the repository's own
        // checkout cannot (workspace-group.tsx:37-38).
        if !lane.isMain, let path = lane.path, !path.isEmpty {
            Button(role: .destructive) {
                onRemoveWorktree(folder.path, path)
            } label: {
                Label("移除工作樹", systemImage: "trash")
            }
        }
    }
}

// MARK: - One conversation under a lane

/// One conversation under a lane.
///
/// The desktop's row carries the title, the preview and the branch
/// (`SidebarSessionRow`); the phone reuses its own row, so this view only
/// adds the indentation the tree gives it.
struct ProjectTreeSessionRow: View {
    let session: SessionInfo

    var body: some View {
        HStack(spacing: Metrics.space2) {
            Image(systemName: "bubble.left")
                .font(.system(size: 10))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 14)
            Text(session.displayTitle)
                .font(Typo.callout)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if let branch = session.gitBranch, !branch.isEmpty {
                Text(branch)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, Metrics.space4)
    }
}
