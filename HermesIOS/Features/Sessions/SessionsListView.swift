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
    @State private var pullRequests = SessionPullRequestStore()
    @State private var query = ""
    @State private var searchResults: [SessionSearchResult] = []
    @State private var isSearching = false
    @State private var filter: SessionListFilter = .all
    @State private var ordering: SessionOrdering = .updated
    @State private var renameTarget: SessionInfo?
    @State private var renameDraft = ""
    @State private var deleteTarget: SessionInfo?
    @State private var projectTarget: SessionInfo?
    // The worktree action a project lane's menu opened.
    @State private var worktreeTarget: WorktreeActionTarget?
    @State private var showImport = false
    @State private var notice: String?
    @State private var collapse = SessionGroupCollapse.shared
    // The grouping the reader picked, shared with the chat drawer.
    @State private var grouping = SessionGroupingStore.shared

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
            // The projects the move-to-project action offers.
            .task { await store.loadProjects() }
            .task {
                await pullRequests.configure(with: settings)
                // The pull request a conversation opened is recovered from
                // its transcript, once. The list is usually already loaded
                // by the time this screen appears, so the first scan runs
                // here rather than waiting for the row count to change.
                await pullRequests.scan(listSessions)
            }
            .task(id: query) { await runSearch() }
            .onChange(of: listSessions.count) { _, _ in
                // Later pages are scanned as they arrive.
                Task { await pullRequests.scan(listSessions) }
            }
            .sheet(isPresented: $showImport) {
                NavigationStack { SessionImportView() }
            }
            .sheet(item: $projectTarget) { session in
                ProjectPickerSheet(
                    projects: store.projects,
                    currentProjectID: session.projectKey,
                    onPick: { project in
                        Task {
                            if await store.moveToProject(session, project: project) {
                                flash("已移到專案「\(project.name)」")
                            } else {
                                flash(store.lastError ?? "無法移到專案")
                            }
                        }
                    },
                    onDetach: {
                        Task {
                            if await store.detachFromProject(session) {
                                flash("已移出專案")
                            } else {
                                flash(store.lastError ?? "無法移出專案")
                            }
                        }
                    }
                )
            }
            .sheet(item: $worktreeTarget) { target in
                switch target.action {
                case .add:
                    AddWorktreeSheet(project: target.project) { path in
                        flash("已建立工作樹：\(path)")
                    }
                case .switchBranch:
                    SwitchBranchSheet(project: target.project) { branch in
                        flash("已切換到分支「\(branch)」")
                    }
                case .remove:
                    RemoveWorktreeSheet(project: target.project) { _ in
                        flash("已移除工作樹")
                    }
                }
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
        if store.isLoadingSessions && listSessions.isEmpty && query.isEmpty {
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
                if group.isHead {
                    // The newest run of conversations carries no title on the
                    // desktop either — it is the untitled head
                    // (apps/desktop/src/lib/session-date-groups.ts). A section
                    // with an empty header would still take up a row, so it
                    // gets none at all.
                    Section {
                        if isExpanded(group) {
                            ForEach(group.items) { item in
                                row(item)
                                    .onAppear {
                                        Task {
                                            await store.loadMoreSessionsIfNeeded(
                                                after: item.id,
                                                scope: store.sessionScope
                                            )
                                        }
                                    }
                            }
                        }
                    }
                } else {
                    Section {
                        if isExpanded(group) {
                            ForEach(group.items) { item in
                                row(item)
                                    // Reaching the last conversation in the list
                                    // grows the window, so the older ones are
                                    // there when they are looked for.
                                    .onAppear {
                                        Task {
                                            await store.loadMoreSessionsIfNeeded(
                                                after: item.id,
                                                scope: store.sessionScope
                                            )
                                        }
                                    }
                            }
                        }
                    } header: {
                        HStack(spacing: Metrics.space2) {
                            SessionGroupHeader(
                                label: group.title,
                                isExpanded: isExpanded(group)
                            ) {
                                collapse.toggle(group.key)
                            }
                            // The desktop's project lane carries the worktree
                            // actions (apps/desktop/src/app/chat/sidebar/projects).
                            // The phone offers them only where the lane is a
                            // project with a folder to point git at.
                            if let project = worktreeProject(for: group) {
                                Menu {
                                    Button {
                                        worktreeTarget = WorktreeActionTarget(project: project, action: .add)
                                    } label: {
                                        Label(WorktreeCopy.addTitle, systemImage: "plus.square.on.square")
                                    }
                                    Button {
                                        worktreeTarget = WorktreeActionTarget(project: project, action: .switchBranch)
                                    } label: {
                                        Label(WorktreeCopy.switchTitle, systemImage: "arrow.triangle.branch")
                                    }
                                    Button {
                                        worktreeTarget = WorktreeActionTarget(project: project, action: .remove)
                                    } label: {
                                        Label(WorktreeCopy.removeTitle, systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundStyle(Palette.textTertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("專案的工作樹動作")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
        // The divider draws its own hairline, so the list's built-in section
        // line would only double it.
        .listSectionSeparator(.hidden)
        .refreshable { await store.loadSessions() }
    }

    private func row(_ item: SessionListItem) -> some View {
        Button {
            Task {
                await store.openSession(item.session)
                router.selectedTab = .chat
            }
        } label: {
            SessionRowView(
                item: item,
                accent: accent,
                pullRequest: pullRequests.pullRequest(for: item.session.id)
            )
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

            // The desktop's shared archive verb restores the row when it
            // already is archived (session-actions-menu.tsx #98813); the
            // archived scope is where the phone meets those rows.
            Button {
                Task { await store.setArchived(item.session, archived: store.sessionScope != .archived) }
            } label: {
                Label(store.sessionScope == .archived ? "取消封存" : "封存",
                      systemImage: store.sessionScope == .archived ? "arrow.up.bin" : "archivebox")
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

            // One read-state item, like the desktop's: the label and the
            // envelope say which way the write goes (closed = unread).
            Button {
                Task { await store.setUnread(item.session, unread: !item.isUnread) }
            } label: {
                Label(item.isUnread ? "標為已讀" : "標為未讀",
                      systemImage: item.isUnread ? "envelope.open" : "envelope")
            }

            Button {
                Task {
                    if await store.branchSession(item.session) {
                        router.selectedTab = .chat
                        flash("已分支出新的對話")
                    }
                }
            } label: {
                Label("從此處分支", systemImage: "arrow.triangle.branch")
            }

            // The desktop offers a move-to-project submenu in the same
            // menu; the phone opens the project list as a sheet.
            Button {
                projectTarget = item.session
            } label: {
                Label("移到專案", systemImage: "folder")
            }
            .disabled(store.projects.isEmpty)

            Button {
                Task { await store.setPinned(item.session, pinned: !item.isPinned) }
            } label: {
                Label(item.isPinned ? "取消置頂" : "置頂", systemImage: "pin")
            }

            Button {
                Task { await store.setArchived(item.session, archived: store.sessionScope != .archived) }
            } label: {
                Label(store.sessionScope == .archived ? "取消封存" : "封存",
                      systemImage: store.sessionScope == .archived ? "arrow.up.bin" : "archivebox")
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
        VStack(spacing: Metrics.space2) {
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

            // The scope the desktop's sidebar and its archived view cover:
            // the profile the gateway is serving, every profile, or only
            // the archived conversations (apps/desktop/src/store/sidebar-archive.ts).
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Metrics.space2) {
                    ForEach(HermesStore.SessionScope.allCases) { scope in
                        FilterChip(title: scope.title, isSelected: store.sessionScope == scope, accent: accent) {
                            store.sessionScope = scope
                            Task { await store.loadSessions() }
                        }
                    }
                }
                .padding(.horizontal, Metrics.space4)
                .padding(.bottom, Metrics.space2)
            }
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
            // The desktop offers this in its filter menu: the newest run of
            // conversations has no header of its own, so this is the only way
            // to fold it away (apps/desktop/src/app/chat/sidebar/filter-menu.tsx).
            Menu {
                Button("全部展開") { collapse.expandAll(groupKeys) }
                Button("全部收合") { collapse.collapseAll(groupKeys) }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .accessibilityLabel("展開或收合全部對話")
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
                Button {
                    Task { await store.markAllRead(displayedItems.map(\.session)) }
                } label: {
                    Label("全部標為已讀", systemImage: "checkmark.circle")
                }
                .disabled(!displayedItems.contains { $0.isUnread })
                // The desktop groups its conversations four ways; the phone
                // offers the same four in the same menu (filter-menu.tsx).
                Menu {
                    ForEach(SessionGroupingMode.allCases) { mode in
                        Button {
                            grouping.mode = mode
                        } label: {
                            Label(mode.title, systemImage: mode.systemImage)
                        }
                    }
                } label: {
                    Label("分組", systemImage: grouping.mode.systemImage)
                }
                Menu {
                    ForEach(SessionOrdering.allCases) { option in
                        Button {
                            ordering = option
                        } label: {
                            Label(option.title, systemImage: option.systemImage)
                        }
                    }
                } label: {
                    Label("排序", systemImage: "clock.arrow.circlepath")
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

    /// The conversations this screen lists.
    ///
    /// The wider list when the screen covers every profile or only the
    /// archived ones, the gateway's own profile otherwise. The chat drawer
    /// and the session picker keep reading the gateway's profile, so
    /// switching the scope here never changes what they show.
    private var listSessions: [SessionInfo] {
        store.sessionScope.isUnified ? store.scopedSessions : store.sessions
    }

    private var displayedItems: [SessionListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [SessionListItem]

        if trimmed.isEmpty {
            base = listSessions.map {
                SessionListItem(session: $0, failureStreak: local.failureStreak(for: $0))
            }
        } else if !searchResults.isEmpty {
            base = searchResults.map { result in
                let known = listSessions.first { $0.id == result.sessionID }
                let streak = known.map { local.failureStreak(for: $0) } ?? 0
                return SessionListItem(result: result, known: known, failureStreak: streak)
            }
        } else {
            // The gateway's index missed it — fall back to what the loaded page
            // carries so a search never comes up empty for no reason.
            let lowered = trimmed.lowercased()
            base = listSessions
                .filter {
                    $0.displayTitle.lowercased().contains(lowered)
                        || ($0.preview ?? "").lowercased().contains(lowered)
                        || ($0.cwd ?? "").lowercased().contains(lowered)
                }
                .map { SessionListItem(session: $0, failureStreak: local.failureStreak(for: $0)) }
        }

        // The ranking is applied here rather than asked of the gateway: the
        // same list is shared with the chat drawer and the session picker,
        // and the desktop ranks its rows on the screen too.
        return ordering.apply(filter.apply(base))
    }

    /// The keys of every group, so all of them can be folded at once.
    private var groupKeys: [String] {
        groups.map(\.key)
    }

    private var groups: [SessionGroup] {
        SessionGrouping.groups(from: displayedItems, mode: grouping.mode, projects: store.projects, currentSessionID: store.currentSessionID)
    }

    private func isExpanded(_ group: SessionGroup) -> Bool {
        !collapse.isCollapsed(group.key)
    }

    /// The project a lane belongs to, when it is one git can act on.
    ///
    /// The lane key carries the project id (SessionGrouping.projectGroups),
    /// and a project without a folder has nowhere to point git at.
    private func worktreeProject(for group: SessionGroup) -> HermesProject? {
        guard group.key.hasPrefix("project:") else { return nil }
        let id = String(group.key.dropFirst("project:".count))
        guard !id.isEmpty, id != "none" else { return nil }
        guard let project = store.projects.first(where: { $0.id == id }) else { return nil }
        guard let root = project.rootPath, !root.isEmpty else { return nil }
        return project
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
