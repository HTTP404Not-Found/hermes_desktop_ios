import SwiftUI
import UIKit

/// The workspace tree of the open session.
///
/// The desktop shows it as a pane beside the conversation; on a phone it is a
/// screen of its own. The tree is remote-machine state, so it is read-only
/// here: the drag-to-attach gesture of the desktop becomes a long-press
/// "附加到對話" action.
struct FilesBrowserView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    @State private var tree = ProjectTreeStore()
    @State private var previewTarget: ProjectFileNode?

    private var accent: Color { settings.accent.fill }

    /// The workspace the tree is rooted at: the working directory of the
    /// session that is open, or the most recent one that has a workspace.
    private var rootPath: String? {
        if let currentID = store.currentSessionID,
           let session = store.sessions.first(where: { $0.id == currentID }),
           let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cwd.isEmpty
        {
            return cwd
        }
        return store.sessions
            .compactMap { $0.cwd?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            content
        }
        .background(Palette.canvas)
        .navigationTitle("檔案")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: rootPath ?? "") {
            await tree.load(root: rootPath, settings: settings)
        }
        .sheet(item: $previewTarget) { node in
            NavigationStack {
                FilePreviewScreen(node: node)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(accent)
                Text(folderName)
                    .font(Typo.section)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                headerActions
            }
            Text(rootPath ?? "尚未選擇工作目錄")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
        .padding(.horizontal, Metrics.space4)
        .padding(.vertical, Metrics.space3)
        .background(Palette.stage)
    }

    private var headerActions: some View {
        HStack(spacing: 6) {
            headerButton(
                systemImage: tree.showIgnored ? "eye.slash" : "eye",
                label: tree.showIgnored ? "隱藏被忽略的檔案" : "顯示被忽略的檔案"
            ) {
                tree.setShowIgnored(!tree.showIgnored)
            }
            headerButton(systemImage: "arrow.clockwise", label: "重新整理") {
                Task { await tree.refresh(settings: settings) }
            }
            headerButton(systemImage: "arrow.down.right.and.arrow.up.left", label: "全部收合") {
                tree.collapseAll()
            }
        }
    }

    private func headerButton(systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 30, height: 30)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.fill8)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var folderName: String {
        guard let rootPath else { return "未開啟專案" }
        return FileFormatting.folderName(of: rootPath)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if rootPath == nil {
            EmptyStateView(
                systemImage: "folder.badge.questionmark",
                title: "未開啟專案",
                message: "目前的對話沒有工作目錄。開啟一個有工作區的對話，就能瀏覽它的檔案。",
                actionTitle: store.sessions.isEmpty ? nil : "重新整理",
                action: store.sessions.isEmpty ? nil : { Task { await tree.load(root: rootPath, settings: settings) } }
            )
        } else if let errorMessage = tree.errorMessage {
            errorState(errorMessage)
        } else if tree.isLoading && tree.rows.isEmpty {
            loadingState
        } else if tree.rows.isEmpty {
            EmptyStateView(
                systemImage: "folder",
                title: "沒有檔案",
                message: tree.showIgnored
                    ? "這個工作目錄沒有可以瀏覽的檔案。"
                    : "這個工作目錄沒有檔案，或所有檔案都被 .gitignore 忽略了。"
            )
        } else {
            treeList
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在讀取工作目錄…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            InlineBanner(kind: .error, title: "無法讀取", message: message)
            SecondaryButton(title: "重新整理", systemImage: "arrow.clockwise") {
                Task { await tree.refresh(settings: settings) }
            }
            Spacer(minLength: 0)
        }
        .padding(Metrics.space4)
    }

    private var treeList: some View {
        List {
            ForEach(tree.rows) { row in
                FileTreeRowView(row: row, accent: accent)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if row.node.isDirectory {
                            Task { await tree.toggle(row.node, settings: settings) }
                        } else {
                            previewTarget = row.node
                        }
                    }
                    .contextMenu {
                        if !row.node.isDirectory {
                            Button {
                                previewTarget = row.node
                            } label: {
                                Label("預覽", systemImage: "eye")
                            }
                            Button {
                                attachToChat(row.node)
                            } label: {
                                Label("附加到對話", systemImage: "paperclip")
                            }
                        }
                        Button {
                            UIPasteboard.general.string = row.node.path
                        } label: {
                            Label("複製路徑", systemImage: "doc.on.doc")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !row.node.isDirectory {
                            Button {
                                attachToChat(row.node)
                            } label: {
                                Label("附加", systemImage: "paperclip")
                            }
                            .tint(accent)

                            Button {
                                UIPasteboard.general.string = row.node.path
                            } label: {
                                Label("複製路徑", systemImage: "doc.on.doc")
                            }
                            .tint(Palette.textSecondary)
                        }
                    }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Palette.canvas)
        .refreshable {
            await tree.refresh(settings: settings)
        }
    }

    // MARK: - Actions

    private func attachToChat(_ node: ProjectFileNode) {
        let reference = "@\(node.path) "
        store.draft = store.draft.isEmpty ? reference : store.draft + " " + reference
        router.selectedTab = .chat
    }
}

// MARK: - Row

private struct FileTreeRowView: View {
    let row: FileTreeRow
    let accent: Color

    var body: some View {
        HStack(spacing: 8) {
            if row.node.isDirectory {
                Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 14)
            } else {
                Color.clear.frame(width: 14)
            }

            Image(systemName: ProjectFileIcon.symbol(for: row.node))
                .font(.system(size: 13))
                .foregroundStyle(row.node.isDirectory ? accent : Palette.textSecondary)
                .frame(width: 20)

            Text(row.node.name)
                .font(Typo.ui)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            if row.isLoading {
                ProgressView().controlSize(.mini)
            }
        }
        .padding(.leading, CGFloat(row.depth) * 16)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}
