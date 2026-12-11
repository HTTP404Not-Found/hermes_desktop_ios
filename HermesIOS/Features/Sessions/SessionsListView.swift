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
    // The pull requests the gateway's git list answered, with their state.
    @State private var prBuckets = SessionPullRequestBucketStore()
    // The filter and view preferences, shared with the other list surfaces.
    @State private var filters = SessionFilterStore.shared
    @State private var showFilterPanel = false
    // The new conversation's own model and folder.
    @State private var showNewSessionOptions = false
    // Whether the options sheet ended with a conversation starting.
    @State private var startedNewSession = false
    @State private var query = ""
    @State private var searchResults: [SessionSearchResult] = []
    @State private var isSearching = false
    @State private var filter: SessionListFilter = .all
    // The ranking and the reader's own order.
    @State private var ordering = SessionOrderingStore.shared
    // The order the reader gave the pinned conversations.
    @State private var pinnedOrder = SessionPinnedOrderStore.shared
    // The exported conversation, handed to the share sheet.
    @State private var shareURL: URL?
    @State private var showShare = false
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
    // The gateway's project tree: the folders and worktree lanes under each
    // project (the desktop's sidebar tree).
    @State private var tree = SessionProjectTreeStore()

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
            // The gateway's project tree, read beside the projects. The
            // desktop's preview limit is three conversations per project,
            // or the whole window when the reader asked for every one
            // (store/projects.ts, `projectTreePreviewLimit`).
            .task { await tree.configure(with: settings) }
            .task(id: listSessions.count) {
                await tree.load(sessions: listSessions, previewLimit: filters.showAllSessions ? 2000 : 3)
            }
            // The profiles the filter panel offers.
            .task { await store.loadProfiles() }
            .task {
                await pullRequests.configure(with: settings)
                // The pull request a conversation opened is recovered from
                // its transcript, once. The list is usually already loaded
                // by the time this screen appears, so the first scan runs
                // here rather than waiting for the row count to change.
                await pullRequests.scan(listSessions)
            }
            .task {
                await prBuckets.configure(with: settings)
                // The pull request list follows the repositories on screen: it
                // is the only source that says which state a pull request is
                // in, and therefore the only one the buckets can read.
                await prBuckets.load(sessions: listSessions, recovered: recoveredPullRequestNumbers)
            }
            .task(id: query) { await runSearch() }
            // The hand-picked order is reconciled against what is on screen
            // (apps/desktop/src/app/chat/sidebar/index.tsx:673-693): a
            // conversation created since the last reconcile stays on top,
            // and an order whose conversations are all gone clears the mode.
            .task(id: listSessions.count) {
                ordering.reconcile(against: listSessions.map(\.id))
            }
            .onChange(of: listSessions.count) { _, _ in
                // Later pages are scanned as they arrive.
                Task { await pullRequests.scan(listSessions) }
                Task { await prBuckets.load(sessions: listSessions, recovered: recoveredPullRequestNumbers) }
            }
            .sheet(isPresented: $showImport) {
                NavigationStack { SessionImportView() }
            }
            // The exported conversation, the same way the chat page hands its
            // own export over (Features/Chat/ChatHomeView.swift).
            .sheet(isPresented: $showShare) {
                SessionShareSheet(items: shareURL.map { [$0] as [Any] } ?? [])
            }
            .sheet(isPresented: $showFilterPanel) {
                SessionFilterPanel(
                    filters: filters,
                    projects: store.projects,
                    profiles: store.profiles,
                    hasCost: hasCost,
                    pullRequests: prBuckets,
                    showsPRRowField: showsPRRowField,
                    narrowsByProfile: narrowsByProfile,
                    groupingMode: grouping.mode,
                    onShowArchived: { applyArchived($0) },
                    onResetDefaults: { resetDefaults() }
                )
            }
            .sheet(isPresented: $showNewSessionOptions, onDismiss: {
                // The list hands the reader to the conversation it started.
                if startedNewSession { router.selectedTab = .chat }
                startedNewSession = false
            }) {
                NewSessionOptionsView(onStart: { startedNewSession = true })
                    .presentationDetents([.large])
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
                        reloadTree()
                    }
                case .switchBranch:
                    SwitchBranchSheet(project: target.project) { branch in
                        flash("已切換到分支「\(branch)」")
                        reloadTree()
                    }
                case .remove:
                    RemoveWorktreeSheet(project: target.project) { _ in
                        flash("已移除工作樹")
                        reloadTree()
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
            // The pinned block: the desktop's sidebar keeps the pinned
            // conversations in a standalone block at the top
            // (apps/desktop/src/app/chat/sidebar/index.tsx:1659-1685). A
            // pinned conversation belongs there and nowhere else, and the
            // block steps aside while the reader is searching.
            if !pinnedItems.isEmpty, query.isEmpty {
                Section {
                    if isPinnedExpanded {
                        ForEach(pinnedItems) { item in
                            row(item)
                        }
                        // The pinned block sorts by hand when it holds more
                        // than one conversation.
                        .onMove { source, destination in
                            var ids = pinnedItems.map(\.id)
                            ids.move(fromOffsets: source, toOffset: destination)
                            pinnedOrder.applyReorder(ids)
                        }
                    }
                } header: {
                    SessionGroupHeader(label: "已釘選", isExpanded: isPinnedExpanded) {
                        collapse.toggle(SessionPinning.sectionKey)
                    }
                }
            }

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
                            .onMove { source, destination in
                                applyManualMove(in: group, from: source, to: destination)
                            }
                        }
                    }
                } else {
                    Section {
                        if isExpanded(group) {
                            // The gateway's tree: the folders and the
                            // worktree lanes under this project. The tree
                            // hands over the structure; the conversations
                            // stay the phone's own rows, which carry the
                            // unread mark, the meta columns and the swipe
                            // actions.
                            if let section = treeSection(for: group) {
                                ProjectTreeView(
                                    sections: [section],
                                    showsSessions: false,
                                    onNewSession: { path in
                                        // The reader starts a conversation in
                                        // that folder; the list hands the
                                        // reader over to it, the way its own
                                        // "new conversation" does.
                                        store.startNewSession(inWorkingDirectory: path)
                                        router.selectedTab = .chat
                                    },
                                    onSwitchBranch: { path, _ in openWorktreeAction(path: path, action: .switchBranch) },
                                    onRemoveWorktree: { repoPath, _ in openWorktreeAction(path: repoPath, action: .remove) }
                                )
                                // The folders under the project are the
                                // project's own area, so a conversation
                                // dropped here belongs to that project.
                                .dropDestination(for: String.self) { ids, _ in
                                    guard let sessionID = ids.first else { return false }
                                    moveSessionToProject(sessionID: sessionID, projectID: section.project.id)
                                    return true
                                }
                            }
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
                            .onMove { source, destination in
                                applyManualMove(in: group, from: source, to: destination)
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
                        // A conversation dropped on a project moves into it
                        // (C5). The desktop drops it on a project row and
                        // makes the same write its own "move to project"
                        // item makes
                        // (apps/desktop/src/app/chat/session-drag.ts:272,391).
                        .dropDestination(for: String.self) { ids, _ in
                            guard let sessionID = ids.first,
                                  let projectID = projectID(for: group) else { return false }
                            moveSessionToProject(sessionID: sessionID, projectID: projectID)
                            return true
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
        HStack(spacing: 0) {
            Button {
                Task {
                    // The reader is opening the conversation, so the answer
                    // is on screen: the background-finished marker retires
                    // (the desktop's clearUnreadOnOpen).
                    SessionFinishedUnreadStore.shared.clear(session: item.session)
                    await store.openSession(item.session)
                    router.selectedTab = .chat
                }
            } label: {
                SessionRowView(
                    item: item,
                    accent: accent,
                    pullRequest: pullRequests.pullRequest(for: item.session.id),
                    pullRequestBadge: prBuckets.badge(for: item.session)
                )
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)

            // The handle that drags the conversation onto a project (C5).
            // The desktop drags the whole row, but the phone's row also
            // answers a long press with its own menu, and the two gestures
            // would fight over it; the handle is a target of its own, so the
            // row keeps its tap, its swipe actions and its menu.
            if grouping.mode == .project {
                dragHandle(for: item)
            }
        }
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
                Task {
                    if item.isUnread {
                        // Reading it retires both sources of the mark: the
                        // gateway's watermark and the phone's own marker.
                        SessionFinishedUnreadStore.shared.clear(session: item.session)
                        await store.setUnread(item.session, unread: false)
                    } else {
                        await store.setUnread(item.session, unread: true)
                    }
                }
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

            // The desktop's session menu exports the conversation from the
            // list itself (session-actions-menu.tsx:660-664); the phone
            // writes the same JSON file and hands it to the share sheet.
            Button {
                Task {
                    if let url = await local.export(item.session) {
                        shareURL = url
                        showShare = true
                    }
                }
            } label: {
                Label("匯出", systemImage: "square.and.arrow.up")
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
                            // The archived scope and the panel's archived
                            // switch are one view seen from two places.
                            filters.showArchived = (scope == .archived)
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
            if filters.narrowsList {
                EmptyStateView(
                    systemImage: "line.3.horizontal.decrease",
                    title: "沒有符合篩選條件的對話",
                    message: "目前的篩選把每一場對話都藏起來了。放寬條件，或把篩選恢復成預設值。",
                    actionTitle: "重設為預設值",
                    action: { resetDefaults() }
                )
            } else if query.isEmpty {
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
            // The desktop's filter menu, as one button. An engaged filter
            // reads as "this control is doing something", never as an accent
            // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx).
            Button {
                showFilterPanel = true
            } label: {
                Image(systemName: filters.filtersActive
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
            }
            .accessibilityLabel("篩選與顯示")
        }
        ToolbarItem(placement: .topBarTrailing) {
            // Dragging a row is how the desktop picks a hand-dragged order
            // (apps/desktop/src/app/chat/sidebar/index.tsx:1447-1450); the
            // phone hands the reorder to the list's own edit mode, which is
            // where iOS puts its reordering handles.
            EditButton()
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showNewSessionOptions = true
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
                // The desktop offers these in its filter menu: the newest run
                // of conversations has no header of its own, so this is the
                // only way to fold it away
                // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx).
                Button("全部展開") { collapse.expandAll(groupKeys) }
                Button("全部收合") { collapse.collapseAll(groupKeys) }
                Button {
                    Task {
                        await store.markAllRead(displayedItems.map(\.session))
                        // The phone's own dots go with the watermark (the
                        // desktop's ackAllSessionsRead retires the markers
                        // of every row it shows).
                        SessionFinishedUnreadStore.shared.clearAll(sessions: displayedItems.map(\.session))
                    }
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
                    // Dragging a row is what picks the hand-dragged order, so
                    // the desktop offers that entry only once it is in effect
                    // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:210-215);
                    // picking a sort key is the way back out of it.
                    ForEach(SessionOrdering.allCases.filter { $0 != .manual || ordering.isManual }) { option in
                        Button {
                            ordering.select(option)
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
        //
        // The desktop narrows the list before it groups it
        // (apps/desktop/src/app/chat/sidebar/index.tsx:521-586), so the
        // filter panel's groups run here, on the flat list, and the grouping
        // sees what is left.
        //
        // A pinned conversation belongs to the pinned block and nowhere else
        // (apps/desktop/src/app/chat/sidebar/index.tsx:669), so the regular
        // groups leave it out.
        let ranked = ordering.ordering.apply(filter.apply(matching(base)))
        let pinned = Set(pinnedItems.map(\.id))
        return ranked.filter { !pinned.contains($0.id) }
    }

    /// The pinned conversations, in the reader's order.
    ///
    /// The desktop resolves the pins the same way: the ids the reader
    /// ordered come first, then the rows the gateway flags as pinned
    /// (apps/desktop/src/app/chat/sidebar/session-index.ts,
    /// `resolvePinnedSessions`).
    private var pinnedItems: [SessionListItem] {
        let items = listSessions.map {
            SessionListItem(session: $0, failureStreak: local.failureStreak(for: $0))
        }
        return SessionPinning.resolve(orderIDs: pinnedOrder.orderIDs, items: items)
    }

    /// Whether the pinned block is open.
    ///
    /// The desktop folds the block away like any other sidebar section
    /// (apps/desktop/src/app/chat/sidebar/index.tsx:1659-1685).
    private var isPinnedExpanded: Bool {
        !collapse.isCollapsed(SessionPinning.sectionKey)
    }

    /// Record the order the reader dragged out.
    ///
    /// The desktop keeps one sequence for the whole sidebar and applies it
    /// inside each group
    /// (apps/desktop/src/app/chat/sidebar/order.ts:143-225), so the group's
    /// new sequence takes the group's old slots in the saved order — the
    /// other groups keep theirs.
    private func applyManualMove(in group: SessionGroup, from source: IndexSet, to destination: Int) {
        var groupIDs = group.items.map(\.id)
        groupIDs.move(fromOffsets: source, toOffset: destination)

        let saved = ordering.orderIDs
        var next: [String] = []
        var inserted = false
        for id in saved {
            if groupIDs.contains(id) {
                if !inserted {
                    next.append(contentsOf: groupIDs)
                    inserted = true
                }
            } else {
                next.append(id)
            }
        }
        if !inserted {
            next.append(contentsOf: groupIDs)
        }
        ordering.setManualOrder(next)
    }

    /// The conversations the filter panel keeps.
    ///
    /// Every group is a union: a conversation survives when its bucket is one
    /// of the checked ones, so checking nothing leaves nothing.
    private func matching(_ items: [SessionListItem]) -> [SessionListItem] {
        items.filter { item in
            let bucket = SessionStatusBucket.bucket(for: item, currentSessionID: store.currentSessionID)
            guard filters.statusBuckets.contains(bucket) else { return false }

            if !filters.projectFilter.isEmpty {
                guard filters.projectFilter.contains(SessionFilterStore.projectKey(for: item.session)) else {
                    return false
                }
            }

            // A list scoped to one profile is already that profile's, so the
            // profile boxes only narrow the list that covers them all.
            if narrowsByProfile, !filters.profileFilter.isEmpty {
                guard filters.profileFilter.contains(SessionFilterStore.profileKey(for: item.session)) else {
                    return false
                }
            }

            guard filters.prBuckets.contains(prBuckets.bucket(for: item.session)) else { return false }
            return true
        }
    }

    /// The keys of every group, so all of them can be folded at once.
    private var groupKeys: [String] {
        groups.map(\.key)
    }

    /// Whether any conversation reports spend: the desktop keeps the cost
    /// field out of the menu until one does.
    private var hasCost: Bool {
        listSessions.contains { $0.cost > 0 }
    }

    /// Whether the pull-request row field has anything to show.
    ///
    /// The desktop only offers the field where `gh` answered; a phone also
    /// has the pull requests the conversations recovered from their
    /// transcripts, so the field stays as long as one of them is known.
    private var showsPRRowField: Bool {
        prBuckets.isAvailable || listSessions.contains { pullRequests.pullRequest(for: $0.id) != nil }
    }

    /// Whether the profile boxes narrow the list: a list scoped to one
    /// profile is already that profile's.
    private var narrowsByProfile: Bool {
        store.sessionScope == .all && store.profiles.count > 1
    }

    /// The pull request numbers the conversations recovered from their
    /// transcripts, which the git list asks about by number.
    private var recoveredPullRequestNumbers: [String: Int] {
        var numbers: [String: Int] = [:]
        for session in listSessions {
            if let number = pullRequests.pullRequest(for: session.id)?.number {
                numbers[session.id] = number
            }
        }
        return numbers
    }

    private var groups: [SessionGroup] {
        let base = SessionGrouping.groups(
            from: displayedItems,
            mode: grouping.mode,
            projects: store.projects,
            tree: ProjectTreeSnapshot(sections: tree.sections, activeProjectID: tree.activeProjectID),
            currentSessionID: store.currentSessionID
        )
        // The reader's own order decides the sequence of the rows inside a
        // group, never the order of the groups themselves
        // (apps/desktop/src/app/chat/sidebar/order.ts:143-225).
        let ordered = base.map { group in
            SessionGroup(
                key: group.key,
                title: group.title,
                isHead: group.isHead,
                items: SessionManualOrder.orderWithinGroup(group.items, savedIDs: ordering.orderIDs)
            )
        }
        // The desktop's project tree previews three conversations per project
        // (apps/desktop/src/store/projects.ts, `projectTreePreviewLimit`);
        // the panel's "show all sessions" switch replaces the preview with
        // the complete list.
        guard grouping.mode == .project, !filters.showAllSessions else { return ordered }
        return ordered.map { group in
            guard group.key.hasPrefix("project:"), group.items.count > 3 else { return group }
            return SessionGroup(
                key: group.key,
                title: group.title,
                isHead: group.isHead,
                items: Array(group.items.prefix(3))
            )
        }
    }

    private func isExpanded(_ group: SessionGroup) -> Bool {
        !collapse.isCollapsed(group.key)
    }

    /// The tree section a project group belongs to.
    ///
    /// The group's key carries the project id (SessionGrouping.projectGroups),
    /// and the tree is the gateway's own answer for that project.
    /// Read the tree again after git changed under it.
    private func reloadTree() {
        tree.invalidateWorktrees()
        Task {
            await tree.load(sessions: listSessions, previewLimit: filters.showAllSessions ? 2000 : 3)
        }
    }

    private func treeSection(for group: SessionGroup) -> ProjectTreeSection? {
        guard group.key.hasPrefix("project:") else { return nil }
        let id = String(group.key.dropFirst("project:".count))
        guard !id.isEmpty, id != "none" else { return nil }
        return tree.sections.first { $0.project.id == id }
    }

    /// Open the worktree sheet for a folder the tree named.
    ///
    /// The sheets take a `HermesProject`, so a folder is matched back to
    /// the project list by its root path.
    private func openWorktreeAction(path: String, action: WorktreeActionTarget.Action) {
        guard let project = store.projects.first(where: { $0.rootPath == path }) else { return }
        worktreeTarget = WorktreeActionTarget(project: project, action: action)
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

    /// The project a group stands for, when it stands for one.
    ///
    /// The group key carries the project id (SessionGrouping.projectGroups);
    /// a date, profile or status group has none, and neither has the bucket
    /// of the conversations no project claimed.
    private func projectID(for group: SessionGroup) -> String? {
        guard group.key.hasPrefix("project:") else { return nil }
        let id = String(group.key.dropFirst("project:".count))
        guard !id.isEmpty, id != "none" else { return nil }
        return id
    }

    /// The handle that drags a conversation onto a project (C5).
    ///
    /// The desktop drops a conversation on a project row and moves it into
    /// that project (apps/desktop/src/app/chat/session-drag.ts:272,391); the
    /// drop is a shortcut onto the very write the row's own "move to
    /// project" item makes, so the phone's handle carries the conversation's
    /// id and the project header does the write.
    private func dragHandle(for item: SessionListItem) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.textTertiary)
            .padding(.leading, Metrics.space2)
            .padding(.vertical, Metrics.space2)
            .contentShape(Rectangle())
            .accessibilityLabel("拖曳這場對話到專案")
            .draggable(item.session.id) {
                SessionRowView(item: item, accent: accent)
                    .frame(maxWidth: 260)
            }
    }

    /// Move the conversation the reader dropped onto a project.
    ///
    /// The desktop's move is two writes: the workspace follows the project
    /// root folder and the membership write files the project onto the
    /// conversation (store/projects.ts::moveSessionToProject). The phone
    /// makes the same two writes through the store.
    private func moveSessionToProject(sessionID: String, projectID: String) {
        guard let session = listSessions.first(where: { $0.id == sessionID }) else { return }
        guard let project = store.projects.first(where: { $0.id == projectID }) else {
            // The gateway's own auto-discovered folders are not stored
            // projects; a conversation can only be filed under a stored one.
            flash("這個資料夾還不是專案，先建立專案才能移入。")
            return
        }
        Task {
            if await store.moveToProject(session, project: project) {
                flash("已移到專案「\(project.name)」")
                reloadTree()
            } else {
                flash(store.lastError ?? "無法移到專案")
            }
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

    /// Show the archived conversations, or the live ones.
    private func applyArchived(_ showArchived: Bool) {
        filters.showArchived = showArchived
        store.sessionScope = showArchived ? .archived : .active
        Task { await store.loadSessions() }
    }

    /// Every knob the filter panel owns, back to the view as it ships.
    ///
    /// The desktop's reset also drops the grouping and the sort
    /// (`resetSidebarView`), and a phone keeps the grouping in a store of
    /// its own.
    private func resetDefaults() {
        filters.resetToDefaults()
        // The desktop's reset drops the hand-picked order along with the
        // sort key (apps/desktop/src/store/layout.ts, `resetSidebarView`).
        ordering.reset()
        grouping.mode = .date
        applyArchived(false)
    }

    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }
}
