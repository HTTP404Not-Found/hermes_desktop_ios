import SwiftUI

/// The working tree's changes, the way the desktop's review pane shows them.
///
/// The desktop keeps the pane beside the conversation with a scope switcher, a
/// tree/list toggle and a ship bar. A phone gets the same three controls on one
/// screen: the scope chips sit above the list, and the totals plus the two
/// bulk actions are pinned to the bottom edge where the thumb already is.
struct ReviewChangesView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var review = ReviewStore()
    @State private var diffTarget: ReviewChange?
    @State private var revertTarget: ReviewChange?
    @State private var showRevertAll = false

    private var accent: Color { settings.accent.fill }

    /// The workspace the review is rooted at: the working directory of the
    /// open session, or the most recent one that has a workspace.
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
        content
            .navigationTitle("變更")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .task(id: rootPath ?? "") {
                await review.load(root: rootPath, settings: settings)
            }
            .refreshable {
                await review.refresh(settings: settings)
            }
            .sheet(item: $diffTarget) { change in
                NavigationStack {
                    ReviewDiffScreen(change: change, review: review)
                }
            }
            .confirmationDialog(
                "捨棄這個檔案的變更？",
                isPresented: Binding(get: { revertTarget != nil }, set: { if !$0 { revertTarget = nil } }),
                presenting: revertTarget
            ) { change in
                Button("捨棄變更", role: .destructive) {
                    Task { await review.revert(change, settings: settings) }
                    revertTarget = nil
                }
                Button("取消", role: .cancel) { revertTarget = nil }
            } message: { change in
                Text("\(change.path) 的修改會永久消失，而且無法復原。")
            }
            .confirmationDialog(
                "捨棄全部變更？",
                isPresented: $showRevertAll
            ) {
                Button("捨棄全部", role: .destructive) {
                    Task { await review.revertAll(settings: settings) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("\(review.changes.count) 個檔案的修改會永久消失，而且無法復原。")
            }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if rootPath == nil {
            EmptyStateView(
                systemImage: "folder.badge.questionmark",
                title: "尚未選擇工作目錄",
                message: "開啟一場有工作目錄的對話後，這裡會列出它的變更。"
            )
        } else if review.isLoading && review.changes.isEmpty {
            ProgressView("正在讀取變更…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if review.changes.isEmpty {
            if let error = review.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法讀取變更",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await review.refresh(settings: settings) }
                }
            } else {
                EmptyStateView(
                    systemImage: "checkmark.seal",
                    title: "沒有變更",
                    message: "這個範圍裡的工作目錄是乾淨的。"
                )
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let error = review.errorMessage {
                Section {
                    InlineBanner(kind: .warning, title: "部分內容讀取失敗", message: error)
                        .listRowInsets(EdgeInsets(top: 8, leading: Metrics.gutter, bottom: 8, trailing: Metrics.gutter))
                }
            }

            Section {
                scopeBar
                    .listRowInsets(EdgeInsets(top: 4, leading: Metrics.gutter, bottom: 4, trailing: Metrics.gutter))
                    .listRowBackground(Color.clear)
            }

            if review.isTreeMode {
                ForEach(review.treeRows) { row in
                    if row.node.isDirectory {
                        Button {
                            review.toggleFolder(row.node)
                        } label: {
                            ReviewFolderRow(row: row)
                        }
                        .buttonStyle(.plain)
                    } else if let change = row.node.change {
                        fileRow(change, depth: row.depth)
                    }
                }
            } else {
                ForEach(review.flatChanges) { change in
                    fileRow(change, depth: 0)
                }
            }
        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom) { shipBar }
    }

    private var scopeBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                ForEach(ReviewScope.allCases) { scope in
                    FilterChip(title: scope.title, isSelected: review.scope == scope, accent: accent) {
                        Task { await review.setScope(scope, settings: settings) }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func fileRow(_ change: ReviewChange, depth: Int) -> some View {
        Button {
            diffTarget = change
        } label: {
            ReviewFileRow(change: change, isBusy: review.busyPaths.contains(change.path))
                .padding(.leading, CGFloat(depth) * 14)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                Task { await review.setStaged(change, staged: !change.isStaged, settings: settings) }
            } label: {
                Label(change.isStaged ? "取消暫存" : "暫存", systemImage: change.isStaged ? "arrow.uturn.backward" : "plus.rectangle.on.folder")
            }
            .tint(accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                revertTarget = change
            } label: {
                Label("捨棄", systemImage: "arrow.counterclockwise")
            }
        }
        .contextMenu {
            Button {
                Task { await review.setStaged(change, staged: !change.isStaged, settings: settings) }
            } label: {
                Label(change.isStaged ? "取消暫存" : "暫存", systemImage: "tray.and.arrow.down")
            }
            Button {
                UIPasteboard.general.string = change.path
            } label: {
                Label("複製路徑", systemImage: "doc.on.doc")
            }
            Button(role: .destructive) {
                revertTarget = change
            } label: {
                Label("捨棄變更", systemImage: "arrow.counterclockwise")
            }
        }
    }

    // MARK: - Bars

    private var shipBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("\(review.changes.count) 個檔案")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
                Text("+\(review.addedCount)")
                    .font(Typo.mono)
                    .foregroundStyle(Palette.badgeGreen)
                Text("−\(review.removedCount)")
                    .font(Typo.mono)
                    .foregroundStyle(Palette.badgeRed)
            }

            HStack(spacing: 10) {
                PrimaryButton(
                    title: "全部暫存",
                    systemImage: "tray.and.arrow.down.fill",
                    accent: accent,
                    isLoading: review.isMutating,
                    isEnabled: review.changes.contains { !$0.isStaged }
                ) {
                    Task { await review.stageAll(settings: settings) }
                }
                SecondaryButton(title: "全部捨棄", systemImage: "arrow.counterclockwise", role: .destructive) {
                    showRevertAll = true
                }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.space3)
        .background {
            Palette.stage.opacity(0.96).ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: Metrics.hairline)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("檢視", selection: Binding(get: { review.isTreeMode }, set: { review.setTreeMode($0) })) {
                    Label("樹狀", systemImage: "list.bullet.indent").tag(true)
                    Label("清單", systemImage: "list.bullet").tag(false)
                }
                Divider()
                Button {
                    Task { await review.refresh(settings: settings) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: review.isTreeMode ? "list.bullet.indent" : "list.bullet")
            }
            .accessibilityLabel("切換檢視")
        }
    }
}

// MARK: - Rows

private struct ReviewFileRow: View {
    let change: ReviewChange
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(change.status)
                .font(Typo.monoTitle)
                .foregroundStyle(Self.tint(for: change.status))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(change.name)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if !change.directory.isEmpty {
                    Text(change.directory)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            if isBusy {
                ProgressView().controlSize(.small)
            }
            if change.isStaged {
                StatusChip(text: "已暫存", kind: .running)
            }
            Text("+\(change.added)")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.badgeGreen)
            Text("−\(change.removed)")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.badgeRed)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// The porcelain letter's colour: added green, deleted red, everything else
    /// neutral, so a glance separates new files from edits.
    static func tint(for status: String) -> Color {
        switch status.uppercased() {
        case "A", "?": return Palette.badgeGreen
        case "D": return Palette.badgeRed
        case "R", "C": return Palette.badgeAmber
        default: return Palette.textSecondary
        }
    }
}

private struct ReviewFolderRow: View {
    let row: ReviewTreeRow

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 18)
            Image(systemName: "folder.fill")
                .font(.system(size: 12))
                .foregroundStyle(Palette.textSecondary)
            Text(row.node.name)
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("+\(row.node.added)")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.badgeGreen)
            Text("−\(row.node.removed)")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.badgeRed)
        }
        .padding(.leading, CGFloat(row.depth) * 14)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

// MARK: - Diff

/// One file's unified diff. The phone reads it; the gateway has no call that
/// would write one back, so there is nothing to edit here.
private struct ReviewDiffScreen: View {
    let change: ReviewChange
    let review: ReviewStore

    @Environment(\.dismiss) private var dismiss
    @State private var diff: String?
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在讀取差異…")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let diff, !diff.isEmpty {
                UnifiedDiffBlock(diff: diff)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.vertical, 12)
            } else {
                EmptyStateView(
                    systemImage: "doc.text.magnifyingglass",
                    title: "沒有差異內容",
                    message: "這個檔案在目前範圍裡沒有可顯示的差異。"
                )
            }
        }
        .navigationTitle(change.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
        .task {
            diff = await review.diff(for: change)
            isLoading = false
        }
    }
}

/// A unified diff as the gateway sends it: added lines green, removed lines
/// red, hunk headers dimmed.
struct UnifiedDiffBlock: View {
    var diff: String

    private var lines: [String] { diff.components(separatedBy: .newlines) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Self.ink(for: line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 1)
                        .background(Self.fill(for: line))
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.sunken)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }

    private static func ink(for line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("@@") {
            return Palette.textTertiary
        }
        if line.hasPrefix("+") { return Palette.badgeGreen }
        if line.hasPrefix("-") { return Palette.badgeRed }
        return Palette.textPrimary
    }

    private static func fill(for line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Palette.badgeGreen.opacity(0.08) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return Palette.badgeRed.opacity(0.08) }
        return Color.clear
    }
}
