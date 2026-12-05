import SwiftUI

/// The conversation list.
///
/// The desktop keeps this inside a narrow sidebar next to a global nav rail; a
/// phone gives it the whole screen, so the status dot, the date dividers and
/// the age label are the three marks that have to survive the move. What the
/// desktop's kebab menu did becomes swipe actions and the long-press menu.
struct SessionsListView: View {

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    @State private var local = SessionsStore()
    @State private var query = ""
    @State private var searchResults: [SessionSearchResult] = []
    @State private var isSearching = false
    @State private var filter: SessionListFilter = .all
    @State private var renameTarget: SessionInfo?
    @State private var renameDraft = ""
    @State private var deleteTarget: SessionInfo?
    @State private var showImport = false
    @State private var notice: String?

    private var accent: Color { settings.accent.fill }

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.canvas.ignoresSafeArea()

                VStack(spacing: 0) {
                    filterBar
                    content
                }
            }
            .navigationTitle("對話")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋對話")
            .toolbar { toolbar }
            .task { await local.configure(with: settings) }
            .task(id: query) { await runSearch() }
            .sheet(isPresented: $showImport) {
                NavigationStack { SessionImportView() }
            }
            .alert("重新命名對話", isPresented: renameBinding) {
                TextField("對話名稱", text: $renameDraft)
                Button("取消", role: .cancel) { renameTarget = nil }
                Button("儲存") { commitRename() }
            } message: {
                Text("新名稱會寫回伺服器上的這場對話。")
            }
            .confirmationDialog(
                "刪除這場對話？",
                isPresented: deleteBinding,
                titleVisibility: .visible
            ) {
                Button("刪除", role: .destructive) { commitDelete() }
                Button("取消", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("刪除後無法復原，連同它的訊息紀錄一起移除。")
            }
            .overlay(alignment: .top) { noticeBanner }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoadingSessions && store.sessions.isEmpty && query.isEmpty {
            ProgressView("正在載入對話…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            emptyState
        } else {
            sessionList
        }
    }

    private var sessionList: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { item in
                        row(item)
                    }
                } header: {
                    Text(group.bucket.title)
                        .font(Typo.caption)
                        .foregroundStyle(Palette.textTertiary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
        .refreshable { await store.loadSessions() }
    }

    private func row(_ item: SessionListItem) -> some View {
        Button {
            Task {
                await store.openSession(item.session)
                router.selectedTab = .chat
            }
        } label: {
            SessionRowView(item: item, accent: accent)
        }
        .buttonStyle(.plain)
        .listRowInsets(
            EdgeInsets(
                top: Metrics.space2,
                leading: Metrics.space4,
                bottom: Metrics.space2,
                trailing: Metrics.space4
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteTarget = item.session
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                Task { await store.setPinned(item.session, pinned: !item.isPinned) }
            } label: {
                Label(item.isPinned ? "取消置頂" : "置頂", systemImage: "pin")
            }
            .tint(accent)

            Button {
                Task { await store.setArchived(item.session, archived: true) }
            } label: {
                Label("封存", systemImage: "archivebox")
            }
            .tint(Palette.warning)
        }
        .contextMenu {
            Button {
                renameDraft = item.session.displayTitle
                renameTarget = item.session
            } label: {
                Label("重新命名", systemImage: "pencil")
            }

            Button {
                Task { await store.setPinned(item.session, pinned: !item.isPinned) }
            } label: {
                Label(item.isPinned ? "取消置頂" : "置頂", systemImage: "pin")
            }

            Button {
                Task { await store.setArchived(item.session, archived: true) }
            } label: {
                Label("封存", systemImage: "archivebox")
            }

            Button {
                SessionClipboard.copy(item.session.id)
                flash("已複製對話 ID")
            } label: {
                Label("複製 ID", systemImage: "doc.on.doc")
            }

            Divider()

            Button(role: .destructive) {
                deleteTarget = item.session
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                ForEach(SessionListFilter.allCases) { option in
                    FilterChip(title: option.title, isSelected: filter == option, accent: accent) {
                        filter = option
                    }
                }
            }
            .padding(.horizontal, Metrics.space4)
            .padding(.vertical, Metrics.space2)
        }
    }

    private var emptyState: some View {
        Group {
            if query.isEmpty {
                EmptyStateView(
                    systemImage: "bubble.left.and.bubble.right",
                    title: "尚無對話",
                    message: "在「對話」分頁開始第一場對話，或從另一台機器匯入 Claude Code 與 Codex 的紀錄。",
                    actionTitle: "開始新對話",
                    action: { router.selectedTab = .chat }
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到符合的對話",
                    message: "試試其他關鍵字，或清除搜尋條件。",
                    actionTitle: "清除搜尋",
                    action: { query = "" }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if isSearching {
                ProgressView()
                    .controlSize(.small)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    store.startNewSession()
                    router.selectedTab = .chat
                } label: {
                    Label("新對話", systemImage: "square.and.pencil")
                }
                Button {
                    showImport = true
                } label: {
                    Label("匯入對話", systemImage: "square.and.arrow.down")
                }
                Button {
                    Task { await store.loadSessions() }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.space4)
                .padding(.top, Metrics.space2)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Data

    private var displayedItems: [SessionListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [SessionListItem]

        if trimmed.isEmpty {
            base = store.sessions.map {
                SessionListItem(session: $0, failureStreak: local.failureStreak(for: $0))
            }
        } else if !searchResults.isEmpty {
            base = searchResults.map { result in
                let known = store.sessions.first { $0.id == result.sessionID }
                let streak = known.map { local.failureStreak(for: $0) } ?? 0
                return SessionListItem(result: result, known: known, failureStreak: streak)
            }
        } else {
            // The gateway's index missed it — fall back to what the loaded page
            // carries so a search never comes up empty for no reason.
            let lowered = trimmed.lowercased()
            base = store.sessions
                .filter {
                    $0.displayTitle.lowercased().contains(lowered)
                        || ($0.preview ?? "").lowercased().contains(lowered)
                        || ($0.cwd ?? "").lowercased().contains(lowered)
                }
                .map { SessionListItem(session: $0, failureStreak: local.failureStreak(for: $0)) }
        }

        return filter.apply(base)
    }

    private var groups: [SessionGroup] {
        var buckets: [SessionDateBucket: [SessionListItem]] = [:]
        for item in displayedItems {
            buckets[SessionClock.bucket(for: item.date), default: []].append(item)
        }
        return SessionDateBucket.allCases.compactMap { bucket in
            guard let items = buckets[bucket], !items.isEmpty else { return nil }
            return SessionGroup(bucket: bucket, items: items)
        }
    }

    private func runSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        try? await Task.sleep(for: .milliseconds(280))
        guard !Task.isCancelled else { return }
        searchResults = await store.search(trimmed)
        isSearching = false
    }

    // MARK: - Actions

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )
    }

    private func commitRename() {
        guard let session = renameTarget else { return }
        renameTarget = nil
        Task {
            if await local.rename(session, to: renameDraft) {
                await store.loadSessions()
            }
        }
    }

    private func commitDelete() {
        guard let session = deleteTarget else { return }
        deleteTarget = nil
        Task { await store.deleteSession(session) }
    }

    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }
}
