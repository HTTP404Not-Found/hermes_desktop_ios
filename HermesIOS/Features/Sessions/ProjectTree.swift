import Foundation
import Observation
import SwiftUI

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
