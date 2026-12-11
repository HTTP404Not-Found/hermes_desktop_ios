import SwiftUI

/// The chat's history, slid out from the leading edge.
///
/// The desktop keeps its sessions in a sidebar beside the conversation; on a
/// phone the same list slides over the chat, so a previous conversation is one
/// swipe away instead of a tab away.
struct ChatHistoryDrawer: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    @State private var query = ""
    @State private var searchResults: [SessionSearchResult] = []
    @State private var isSearching = false
    @State private var collapse = SessionGroupCollapse.shared
    // The grouping the reader picked, shared with the session list.
    @State private var grouping = SessionGroupingStore.shared
    // The filter and view preferences, shared with the conversation list.
    @State private var filters = SessionFilterStore.shared
    // The pull requests the gateway's git list answered.
    @State private var prBuckets = SessionPullRequestBucketStore()
    @State private var showFilterPanel = false
    // The new conversation's own model and folder.
    @State private var showNewSessionOptions = false
    // Whether the options sheet ended with a conversation starting, so the
    // drawer closes with it instead of on a cancel.
    @State private var startedNewSession = false

    private var accent: Color { settings.accent.fill }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                header
                newSession
                SearchField(text: $query, placeholder: "搜尋對話")
                    .padding(.horizontal, Metrics.space4)
                    .padding(.bottom, Metrics.space2)
                content
            }
            .frame(width: min(320, geometry.size.width * 0.85), alignment: .top)
            .frame(maxHeight: .infinity)
            .background(Palette.sidebar)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(width: Metrics.hairline)
            }
            .shadow(color: .black.opacity(0.35), radius: Metrics.shadowFloating.radius, x: 6, y: 0)
        }
        .task(id: query) { await runSearch() }
        // The projects the project grouping names.
        .task { await store.loadProjects() }
        // The drawer is rebuilt on every presentation: reload so rows that
        // finished in the background carry the gateway's derived unread flag
        // by the time the reader looks (the desktop lights them live).
        .task { await store.loadSessions() }
        // The profiles the filter panel offers.
        .task { await store.loadProfiles() }
        // The pull requests the git list answers, so the pull-request boxes
        // in the panel have something to filter by.
        .task {
            await prBuckets.configure(with: settings)
            await prBuckets.load(sessions: store.sessions, recovered: [:])
        }
        // The sessions load beside this one, so the first read can find an
        // empty list; the rows that arrive afterwards carry the branches the
        // pull requests are asked about, so the list follows them (the
        // conversation list does the same).
        .onChange(of: store.sessions.count) { _, _ in
            Task { await prBuckets.load(sessions: store.sessions, recovered: [:]) }
        }
        .sheet(isPresented: $showFilterPanel) {
            SessionFilterPanel(
                filters: filters,
                projects: store.projects,
                profiles: store.profiles,
                hasCost: store.sessions.contains { $0.cost > 0 },
                pullRequests: prBuckets,
                showsPRRowField: prBuckets.isAvailable,
                narrowsByProfile: narrowsByProfile,
                groupingMode: grouping.mode,
                onShowArchived: { applyArchived($0) },
                onResetDefaults: { resetDefaults() }
            )
            .sheet(isPresented: $showNewSessionOptions, onDismiss: {
                // The drawer closes only when a conversation actually started;
                // a cancel leaves the list as it was.
                if startedNewSession { close() }
                startedNewSession = false
            }) {
                NewSessionOptionsView(onStart: { startedNewSession = true })
                    .presentationDetents([.large])
            }
        }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack {
            Text("對話")
                .font(Typo.section)
                .foregroundStyle(Palette.textPrimary)
            Spacer()
            // The desktop offers this in its filter menu: the newest run of
            // conversations has no header of its own, so this is the only way
            // to fold it away (apps/desktop/src/app/chat/sidebar/filter-menu.tsx).
            Menu {
                // The desktop's filter menu hangs off the sidebar header
                // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx); the
                // drawer's header menu is the same place on a phone.
                Button {
                    showFilterPanel = true
                } label: {
                    Label("篩選與顯示", systemImage: filters.filtersActive
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                }
                Button("全部展開") { collapse.expandAll(groupKeys) }
                Button("全部收合") { collapse.collapseAll(groupKeys) }
                // The desktop groups its conversations four ways; the phone
                // offers the same four in the same menu.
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
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
            .accessibilityLabel("展開或收合全部對話")
            Button("關閉") { close() }
                .font(Typo.callout)
                .foregroundStyle(accent)
        }
        .padding(.horizontal, Metrics.space4)
        .padding(.top, Metrics.space5)
        .padding(.bottom, Metrics.space3)
    }

    private var newSession: some View {
        Button {
            showNewSessionOptions = true
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22)
                Text("新對話")
                    .font(Typo.body.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Metrics.space4)
            .padding(.vertical, Metrics.space3)
            // The empty stretch beside the label is a spacer, which takes no
            // taps: without this only the icon and the text are the button.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Switching away mid-turn would drop the rest of its events.
        .disabled(store.isStreaming)
        .opacity(store.isStreaming ? Metrics.disabledOpacity : 1)
    }

    @ViewBuilder
    private var content: some View {
        if store.isLoadingSessions && store.sessions.isEmpty && query.isEmpty {
            ProgressView("正在載入對話…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            EmptyStateView(
                systemImage: query.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                title: query.isEmpty ? "尚無對話" : "找不到符合的對話",
                message: query.isEmpty ? "在「對話」分頁開始第一場對話。" : "試試其他關鍵字。"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groups) { group in
                    if group.isHead {
                        // The newest run of conversations carries no title on
                        // the desktop either — it is the untitled head
                        // (apps/desktop/src/lib/session-date-groups.ts). A
                        // section with an empty header would still take up a
                        // row, so it gets none at all.
                        Section {
                            if isExpanded(group) {
                                ForEach(group.items) { item in
                                    row(item)
                                        .onAppear {
                                            Task {
                                                await store.loadMoreSessionsIfNeeded(after: item.id)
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
                                        // Reaching the last conversation in the
                                        // list grows the window, so the older ones
                                        // are there when they are looked for.
                                        .onAppear {
                                            Task {
                                                await store.loadMoreSessionsIfNeeded(after: item.id)
                                            }
                                        }
                                }
                            }
                        } header: {
                            SessionGroupHeader(
                                label: group.title,
                                isExpanded: isExpanded(group)
                            ) {
                                collapse.toggle(group.key)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(Metrics.space3)
            // The divider draws its own hairline, so the list's built-in
            // section line would only double it.
            .listSectionSeparator(.hidden)
            .refreshable { await store.loadSessions() }
        }
    }

    private func row(_ item: SessionListItem) -> some View {
        Button {
            Task {
                // The conversation is on screen from here on: its
                // background-finished marker retires (the desktop's
                // clearUnreadOnOpen).
                SessionFinishedUnreadStore.shared.clear(session: item.session)
                await store.openSession(item.session)
                close()
            }
        } label: {
            SessionRowView(item: item, accent: accent, showsCheck: store.currentSessionID == item.id)
                // The whole row is the target, not only the text in it.
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isStreaming)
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
    }

    // MARK: - Data

    private var items: [SessionListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return store.sessions.map { SessionListItem(session: $0, failureStreak: 0) }
        }
        if !searchResults.isEmpty {
            return searchResults.map { result in
                let known = store.sessions.first { $0.id == result.sessionID }
                return SessionListItem(result: result, known: known, failureStreak: 0)
            }
        }
        // The gateway's index missed it — fall back to what the loaded page
        // carries so a search never comes up empty for no reason.
        let lowered = trimmed.lowercased()
        return store.sessions
            .filter {
                $0.displayTitle.lowercased().contains(lowered)
                    || ($0.preview ?? "").lowercased().contains(lowered)
            }
            .map { SessionListItem(session: $0, failureStreak: 0) }
    }

    private var groups: [SessionGroup] {
        // The desktop narrows the list before it groups it
        // (apps/desktop/src/app/chat/sidebar/index.tsx:521-586), so the
        // narrowing runs here, on the flat list, and the grouping sees what
        // is left.
        SessionGrouping.groups(
            from: narrowing.apply(items),
            mode: grouping.mode,
            projects: store.projects,
            currentSessionID: store.currentSessionID
        )
    }

    /// The narrowing the preferences apply.
    private var narrowing: SessionFilterNarrowing {
        SessionFilterNarrowing(
            filters: filters,
            pullRequests: prBuckets,
            currentSessionID: store.currentSessionID,
            narrowsByProfile: narrowsByProfile
        )
    }

    /// Whether the profile boxes narrow anything: a list scoped to one
    /// profile is already that profile's.
    private var narrowsByProfile: Bool {
        store.sessionScope == .all && store.profiles.count > 1
    }

    /// Show the archived conversations, or the live ones.
    private func applyArchived(_ showArchived: Bool) {
        filters.showArchived = showArchived
        store.sessionScope = showArchived ? .archived : .active
        Task { await store.loadSessions() }
    }

    /// Every knob the filter panel owns, back to the view as it ships.
    private func resetDefaults() {
        filters.resetToDefaults()
        grouping.mode = .date
        applyArchived(false)
    }

    /// The keys of every group, so all of them can be folded at once.
    private var groupKeys: [String] {
        groups.map(\.key)
    }

    private func isExpanded(_ group: SessionGroup) -> Bool {
        !collapse.isCollapsed(group.key)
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

    private func close() {
        withAnimation(.easeOut(duration: 0.25)) {
            router.isSidebarPresented = false
        }
    }
}
