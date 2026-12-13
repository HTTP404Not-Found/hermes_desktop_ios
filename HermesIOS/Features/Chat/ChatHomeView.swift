import SwiftUI
import UIKit

struct ChatHomeView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    @State private var showModelPicker = false
    // The new conversation's own model and folder, the desktop's fresh-chat
    // options (apps/desktop/src/app/session/hooks/use-session-actions/session-create-request.ts:180-197).
    @State private var showNewSessionOptions = false
    // Find inside the conversation being read — the desktop's find bar,
    // scoped to the chat the reader is on
    // (apps/desktop/src/lib/find-in-page-scope.ts).
    @State private var search = TranscriptSearch()
    // The rest of the conversation is on its way in.
    @State private var isSearching = false
    @State private var showPreview = false
    @State private var showStatus = false
    @State private var showApprovals = false
    @State private var showCommandPalette = false
    /// The chat screen's own session store: rename and export live in
    /// SessionsStore (the same client the list and detail screens use); the
    /// rest of the actions menu rides on the shared store.
    @State private var local = SessionsStore()
    @State private var renameTarget: SessionInfo?
    @State private var renameDraft = ""
    @State private var deleteTarget: SessionInfo?
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var notice: String?
    @State private var showClarify = false
    @State private var approvals = ApprovalQueue()
    @State private var clarify = ClarifyModel()
    /// The "/" palette's entries, fetched from the gateway when the prompt
    /// starts with a slash.
    @State private var slashEntries: [SlashCommandEntry]?
    @State private var isSlashLoading = false
    @State private var slashQuery = ""
    /// Whether the transcript is pinned to its bottom.
    ///
    /// The desktop pins the transcript while the agent writes and releases the
    /// pin the moment the reader scrolls up, so a reader who scrolls back to
    /// re-read a paragraph is not yanked away by the next token.
    @State private var isPinnedToBottom = true
    /// Bumped to ask the transcript to jump to its bottom.
    ///
    /// The composer and the transcript live in different scopes, so the
    /// request travels as a counter rather than as a scroll proxy.
    @State private var scrollToBottomToken = 0
    /// The composer's height, watched so the transcript can re-pin when the
    /// input field grows.
    @State private var composerHeight: CGFloat = 0

    private var accent: Color { settings.accent.fill }

    /// The palette opens when the prompt starts with a slash, the way the
    /// desktop opens it. Reading the draft here is what makes this view
    /// observe it — the composer only holds a binding.
    private var showsSlashPalette: Bool {
        let trimmed = store.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") && !trimmed.contains(" ")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if store.turns.isEmpty {
                    ConversationEmptyState(accent: accent) { suggestion in
                        store.draft = suggestion
                    }
                } else {
                    transcript
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if search.isOpen {
                    TranscriptSearchBar(
                        search: search,
                        accent: accent,
                        isLoading: isSearching || store.isLoadingOlderMessages,
                        onStep: { delta in search.step(delta) }
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    // The subagent shelf sits above the composer, the way the
                    // desktop's status stack does.
                    SubagentSectionView(
                        subagents: store.subagentRoster(for: store.runtimeSessionID ?? store.currentSessionID).items,
                        accent: Primitive.violet,
                        sessionID: store.runtimeSessionID ?? store.currentSessionID,
                        branches: store.subagentBranches[store.runtimeSessionID ?? store.currentSessionID ?? ""] ?? [:]
                    )
                    Composer(
                        text: Bindable(store).draft,
                        isStreaming: store.isStreaming,
                        isDictating: false,
                        accent: accent,
                        onSend: { text in
                            slashEntries = nil
                            Task { await store.send(text) }
                        },
                        onStop: { store.cancelStreaming() },
                        onDictate: {},
                        onNewSession: { showNewSessionOptions = true },
                        slashEntries: slashEntries,
                        isSlashLoading: isSlashLoading
                    )
                }
                .background {
                    // The desktop measures its composer and grows the
                    // transcript's bottom clearance to match, so the reply
                    // never hides behind the input field. The phone's inset
                    // does the same; what it still needs is to re-pin the
                    // transcript when the composer changes height.
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: ComposerHeightKey.self,
                            value: geometry.size.height
                        )
                    }
                }
            }
            .overlay {
                if let stranded = store.resumeExhaustedSessionID {
                    ResumeExhaustedView(
                        sessionID: stranded,
                        onRetry: { Task { await store.retryResume() } },
                        onStartNew: { store.startNewSession() }
                    )
                }
            }
            .onPreferenceChange(ComposerHeightKey.self) { height in
                // The composer publishes its height from the safe-area inset,
                // which is a sibling of the transcript, so the reading has to
                // happen here — on the view that owns both.
                composerHeight = height
            }
            .onChange(of: composerHeight) { _, _ in
                // The composer grew or shrank; the transcript's visible area
                // moved with it. Re-pin so the reply does not jump away.
                guard isPinnedToBottom else { return }
                scrollToBottomToken &+= 1
            }
            .animation(.easeInOut(duration: 0.18), value: isPinnedToBottom)
            .onChange(of: store.draft) { _, value in
                loadSlashEntries(for: value)
            }
            .onChange(of: store.modelPickerOpenRequest) { _, _ in
                showModelPicker = true
            }
            // The conversation is on screen from here on, however it was
            // opened: its background-finished marker retires. Clearing it
            // where the conversation is shown (and not at every entry point)
            // also covers the paths the store opens on its own — a branch's
            // child conversation, opening one by id, the cold start that
            // reopens the last conversation. The task runs on appear too, so
            // a conversation that was already current when the chat page
            // showed up is cleared as well.
            .task(id: store.currentSessionID) {
                guard router.selectedTab == .chat, let id = store.currentSessionID else { return }
                SessionFinishedUnreadStore.shared.clear(
                    sessionID: id,
                    sessions: store.sessions + store.scopedSessions
                )
            }
            .onChange(of: router.selectedTab) { _, _ in
                guard router.selectedTab == .chat, let id = store.currentSessionID else { return }
                SessionFinishedUnreadStore.shared.clear(
                    sessionID: id,
                    sessions: store.sessions + store.scopedSessions
                )
            }
            .task {
                #if DEBUG
                // A test cannot drive the system photo picker, so one can hand
                // the app an image to attach. Debug builds only.
                if ProcessInfo.processInfo.environment["HERMES_TEST_PENDING_IMAGE"] == "1",
                   store.pendingImages.isEmpty {
                    let square = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
                        UIColor.systemBlue.setFill()
                        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
                    }
                    if let image = ImageDownscale.prepare(square) {
                        store.addPendingImage(image)
                    }
                }
                #endif
            }
            .navigationTitle(currentTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .sheet(isPresented: $showModelPicker) {
                ModelPickerSheet()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showNewSessionOptions) {
                NewSessionOptionsView()
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showCommandPalette) {
                CommandPaletteView()
            }
            .task { await local.configure(with: settings) }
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
            .sheet(isPresented: $showShare) {
                SessionShareSheet(items: shareURL.map { [$0] as [Any] } ?? [])
            }
            .overlay(alignment: .top) {
                if let notice {
                    InlineBanner(kind: .success, title: notice)
                        .padding(.horizontal, Metrics.space4)
                        .padding(.top, Metrics.space2)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            // The expensive-model guard's question: the gateway's own
            // confirm_message is the body; confirming re-sends the same
            // switch with confirm_expensive_model, the desktop's flow.
            .alert(
                "切換模型？",
                isPresented: Binding(
                    get: { store.modelSwitchConfirm != nil },
                    set: { if !$0 { store.modelSwitchConfirm = nil } }
                ),
                presenting: store.modelSwitchConfirm
            ) { pending in
                Button("確認切換") { store.confirmModelSwitch(pending) }
                Button("取消", role: .cancel) { }
            } message: { pending in
                Text(pending.message)
            }
            .sheet(isPresented: $showPreview) {
                PreviewPane()
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showStatus) {
                SessionStatusSheet()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showApprovals) {
                ApprovalSheet(
                    queue: approvals,
                    onApprove: { request, always in
                        Task {
                            await store.answerApproval(
                                promptID: request.promptID,
                                choice: always ? "always" : "once"
                            )
                        }
                    },
                    onDeny: { request, reason in
                        Task {
                            await store.answerApproval(promptID: request.promptID, choice: "deny", reason: reason)
                        }
                    },
                    onSkip: { request in
                        Task { await store.answerApproval(promptID: request.promptID, choice: "deny") }
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showClarify) {
                ClarifySheet(
                    model: clarify,
                    onConfirm: { answers in
                        let promptID = clarify.promptID
                        Task { await store.answerClarify(promptID: promptID, answers: answers) }
                        showClarify = false
                    },
                    onSkip: {
                        let promptID = clarify.promptID
                        Task { await store.answerClarify(promptID: promptID, answers: [:]) }
                        showClarify = false
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .onChange(of: store.pendingPrompts) { _, prompts in
                sync(prompts)
            }
            .overlay {
                if router.isSidebarPresented {
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.35)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    router.isSidebarPresented = false
                                }
                            }
                        ChatHistoryDrawer()
                            .transition(.move(edge: .leading))
                    }
                }
            }
            .simultaneousGesture(
                // A swipe from the leading edge opens the history, the way the
                // desktop reveals its sidebar. It runs beside the transcript's
                // own scrolling, and only a drag that starts at the edge and
                // goes sideways counts.
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .onEnded { value in
                        guard !router.isSidebarPresented,
                              value.startLocation.x < 24,
                              value.translation.width > 60,
                              abs(value.translation.width) > 2 * abs(value.translation.height)
                        else { return }
                        withAnimation(.easeOut(duration: 0.25)) {
                            router.isSidebarPresented = true
                        }
                    }
            )
        }
    }

    // MARK: - Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    // The top of the conversation. Its offset inside the scroll
                    // view is the scroll position, and unlike the bottom edge
                    // it does not move when a reply arrives — so it is what
                    // tells the reader's scroll apart from the conversation
                    // growing.
                    Color.clear
                        .frame(height: 0)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: ThreadTopOffsetKey.self,
                                    value: geometry.frame(in: .named(ThreadScroll.space)).minY
                                )
                            }
                        }
                    // The desktop's "show earlier" edge button (thread/list.tsx
                    // TranscriptEdgeButton; the copy is i18n zh.ts showEarlier).
                    // The anchor lives inside the action, not in a stale @State:
                    // remember the row the reader was at, load the older page,
                    // and put that row back on screen only when the prepend
                    // landed — an empty page leaves the reader untouched.
                    if store.hasOlderMessages {
                        Button {
                            let anchor = store.turns.first?.id
                            let countBefore = store.turns.count
                            Task {
                                await store.loadOlderMessages()
                                guard store.turns.count > countBefore, let anchor else { return }
                                proxy.scrollTo(anchor, anchor: .top)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if store.isLoadingOlderMessages {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10))
                                }
                                Text("顯示更早的訊息")
                                    .font(Typo.callout)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.textSecondary)
                        .disabled(store.isLoadingOlderMessages)
                    }
                    ForEach(store.turns) { turn in
                        MessageRow(turn: turn, accent: accent, promptPin: promptPin)
                            .id(turn.id)
                            .modifier(UserRowFrameReporter(turnID: turn.id))
                            .overlay {
                                // The find bar marks the turns that hold the
                                // words, and the one the reader is standing on.
                                if search.isActive(turn) {
                                    RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous)
                                        .strokeBorder(accent, lineWidth: 2)
                                } else if search.isMatch(turn) {
                                    RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous)
                                        .strokeBorder(accent.opacity(0.35), lineWidth: 1)
                                }
                            }
                    }
                    if store.isStreaming {
                        ToolActivityStrip(
                            calls: store.activeToolCalls,
                            reasoning: store.pendingReasoning,
                            accent: accent
                        )
                        .id("__activity__")
                    }
                    Color.clear.frame(height: 1).id("__bottom__")
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.trailing, railVisible ? 26 : 0)
                .padding(.top, 10)
                .background {
                    // The transcript's own height: it changes only when the
                    // conversation grows.
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: ThreadContentHeightKey.self,
                            value: geometry.size.height
                        )
                    }
                }
            }
            .background {
                // The transcript's visible height, so the distance from the
                // bottom can be worked out.
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: ThreadViewportHeightKey.self,
                        value: geometry.size.height
                    )
                }
            }
            .coordinateSpace(name: ThreadScroll.space)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: search.activeTurnID) { _, turnID in
                // The reader's place is the turn the find bar stands on.
                guard let turnID else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(turnID, anchor: .center)
                }
            }
            .onChange(of: search.query) { _, _ in
                Task { await runSearch() }
            }
            .onChange(of: store.turns.count) { _, _ in
                // A streamed reply grew the transcript: the matches are
                // looked up again so the reader's place survives.
                search.refresh(in: store.turns)
            }
            .onPreferenceChange(ThreadTopOffsetKey.self) { offset in
                topOffset = offset
                updatePinning()
            }
            .onPreferenceChange(ThreadContentHeightKey.self) { height in
                contentHeight = height
            }
            .onPreferenceChange(ThreadViewportHeightKey.self) { height in
                viewportHeight = height
            }
            .onPreferenceChange(UserRowFramesKey.self) { frames in
                // Merged, not replaced: a row that leaves the lazy stack stops
                // reporting, and its last known position — above the top — is
                // what the pin and the rail need.
                for (id, minY) in frames { userRowFrames[id] = minY }
                updateTimelineActive()
            }
            .overlay(alignment: .trailing) {
                // The desktop's timeline rail: absolute, vertically centred,
                // capped at half the thread (timeline.tsx). It exists once
                // there is a user message to navigate.
                if railVisible {
                    TimelineRailView(
                        entries: timelineEntries,
                        activeIndex: timelineActiveIndex,
                        accent: accent,
                        heightCap: viewportHeight > 0 ? viewportHeight * 0.5 : 0
                    ) { entry in
                        proxy.scrollTo(entry.id, anchor: .top)
                    }
                }
            }
            .overlay(alignment: .top) {
                // The prompt the desktop keeps at the top of the transcript
                // while the reply scrolls under it (prompt-pin.ts).
                if let pinnedTurn {
                    PinnedPromptBar(text: pinnedTurn.text, accent: accent) {
                        promptPin.setPinned(false)
                    }
                }
            }
            .onChange(of: scrollToBottomToken) { _, _ in
                proxy.scrollTo("__bottom__", anchor: .bottom)
            }
            .onChange(of: store.turns.count) { _, _ in
                scrollToBottom(proxy, animated: true)
            }
            .onChange(of: store.turns.last?.text) { _, _ in
                // A streaming reply grows the last turn. The desktop follows it
                // only while the transcript is pinned — a reader who scrolled
                // up stays where they are.
                scrollToBottom(proxy, animated: false)
            }
            .overlay(alignment: .bottom) {
                // The pill lives inside the reader so it can drive the scroll.
                if !isPinnedToBottom {
                    jumpToBottom(proxy)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
    }

    /// Where the top of the conversation sits inside the scroll view.
    @State private var topOffset: CGFloat = 0
    @State private var userRowFrames: [String: CGFloat] = [:]
    @State private var promptPin = PromptPinState()
    @State private var timelineActiveIndex: Int?

    /// The rail's ticks: one per user message (the desktop derives them the
    /// same way in thread/timeline.tsx).
    private var timelineEntries: [TimelineEntry] {
        TimelineData.entries(from: store.turns)
    }

    /// The rail shows when it has something to navigate and the appearance
    /// setting leaves it on (the desktop gates on hideThreadTimeline, whose
    /// default keeps the rail visible).
    private var railVisible: Bool {
        settings.showTimelineRail && !timelineEntries.isEmpty
    }

    /// The prompt the transcript holds at its top while the rest scrolls
    /// under it (the desktop's sticky prompt): the newest user message that
    /// has scrolled past the top edge.
    private var pinnedTurn: HermesTurn? {
        guard promptPin.pinned else { return nil }
        for turn in store.turns.reversed() where turn.role == .user {
            if let minY = userRowFrames[turn.id], minY < 0 { return turn }
        }
        return nil
    }

    /// The active tick: the last user row at or above the viewport top, the
    /// first one when none has crossed yet — the rail's approximation of the
    /// desktop's scroll tracking.
    private func updateTimelineActive() {
        let entries = timelineEntries
        guard !entries.isEmpty else {
            timelineActiveIndex = nil
            return
        }
        var bestIndex: Int?
        var bestMinY: CGFloat = -.greatestFiniteMagnitude
        for (index, entry) in entries.enumerated() {
            guard let minY = userRowFrames[entry.id], minY <= 4 else { continue }
            if minY > bestMinY {
                bestMinY = minY
                bestIndex = index
            }
        }
        timelineActiveIndex = bestIndex ?? 0
    }
    /// The transcript's height, which changes when the conversation grows.
    @State private var contentHeight: CGFloat = 0
    /// The transcript's visible height.
    @State private var viewportHeight: CGFloat = 0

    /// Follow the reply while the transcript is pinned; stop following the
    /// moment the reader scrolls away from the bottom.
    /// Look the words up in the conversation.
    ///
    /// The desktop's find-in-page walks the rendered transcript, which holds
    /// every message of the chat. The phone's transcript is a window: the
    /// older messages arrive page by page ("顯示更早的訊息"), so a search
    /// pulls the rest of the conversation in first and then looks at all of
    /// it.
    private func runSearch() async {
        isSearching = true
        defer { isSearching = false }
        // Bounded: a page that does not arrive must not spin here. The
        // window only grows when a page lands, so the count is what says
        // the page came.
        var pages = 0
        while store.hasOlderMessages, !store.isLoadingOlderMessages, pages < 50 {
            let before = store.turns.count
            await store.loadOlderMessages()
            guard store.turns.count > before else { break }
            pages += 1
        }
        search.refresh(in: store.turns)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard isPinnedToBottom else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo("__bottom__", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("__bottom__", anchor: .bottom)
        }
    }

    /// Track whether the reader is at the bottom.
    ///
    /// The desktop measures the distance from the bottom in pixels and treats
    /// anything inside 8 px as "at the bottom"; the phone works out the same
    /// distance from the scroll position and the content's height.
    ///
    /// The scroll position is read from the *top* of the conversation, because
    /// that is the edge that only moves when the reader scrolls. The bottom
    /// edge moves as well whenever a reply arrives, and reading it there
    /// would release the pin on the way to the bottom.
    private func updatePinning() {
        guard viewportHeight > 0, contentHeight > 0 else { return }
        // The offset is negative the further the reader has scrolled down.
        let scrolled = -topOffset
        // How far past the end of the content the viewport reaches.
        let distance = contentHeight - scrolled - viewportHeight
        isPinnedToBottom = distance <= ThreadScroll.stickyThreshold
    }

    /// The floating "back to the latest" control.
    ///
    /// The desktop floats one just above the composer; tapping it re-arms the
    /// pin so the reply follows again.
    private func jumpToBottom(_ proxy: ScrollViewProxy) -> some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                isPinnedToBottom = true
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("__bottom__", anchor: .bottom)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                    Text("回到最新")
                        .font(Typo.meta)
                }
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background {
                    Capsule(style: .continuous)
                        .fill(Palette.elevated)
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到最新訊息")
            Spacer(minLength: 0)
        }
        .padding(.bottom, 8)
    }

    // MARK: - Slash palette

    /// Ask the gateway for the commands this deployment offers.
    ///
    /// The list is fetched, not hardcoded: the gateway knows the goal
    /// commands, the profile's skills and the options, and they change with
    /// the deployment.
    private func loadSlashEntries(for text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/"), !trimmed.contains(" ") else {
            slashEntries = nil
            isSlashLoading = false
            return
        }
        guard trimmed != slashQuery else { return }
        slashQuery = trimmed
        isSlashLoading = true
        Task {
            let entries = await store.slashCompletions(for: trimmed)
            // A newer keystroke already asked again.
            guard slashQuery == trimmed else { return }
            slashEntries = entries.isEmpty ? nil : entries
            isSlashLoading = false
        }
    }

    // MARK: - Chrome

    private var currentSession: SessionInfo? {
        guard let id = store.currentSessionID else { return nil }
        return store.sessions.first(where: { $0.id == id })
    }

    private var currentTitle: String {
        currentSession?.displayTitle ?? "新對話"
    }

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
                flash("已更新對話名稱。")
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

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                withAnimation(.easeOut(duration: 0.25)) {
                    router.isSidebarPresented = true
                }
            } label: {
                Image(systemName: "list.bullet")
            }
            .accessibilityLabel("對話清單")
        }

        ToolbarItem(placement: .principal) {
            Button {
                showModelPicker = true
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.connection.isConnected ? Palette.live : Palette.danger)
                        .frame(width: 6, height: 6)
                    Text(modelLabel)
                        .font(Typo.subhead.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
            }
            .accessibilityLabel("選擇模型")
        }

        ToolbarItem(placement: .topBarTrailing) {
            // The desktop's ⌘K palette (command-palette/index.tsx); the phone
            // has no keyboard shortcut, so it gets a button (G2).
            Button {
                showCommandPalette = true
            } label: {
                Image(systemName: "command")
            }
            .accessibilityLabel("命令面板")
        }

        ToolbarItem(placement: .topBarTrailing) {
            // The desktop's find-in-page, scoped to the chat the reader is on
            // (apps/desktop/src/lib/find-in-page-scope.ts).
            Button {
                search.isOpen = true
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("在對話裡搜尋")
        }

        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showStatus = true
                } label: {
                    Label("工作狀態", systemImage: "waveform.path.ecg")
                }
                Button {
                    showApprovals = true
                } label: {
                    Label("待核准項目", systemImage: "checkmark.shield")
                }
                Button {
                    showPreview = true
                } label: {
                    Label("預覽", systemImage: "rectangle.split.2x1")
                }
                if let session = currentSession {
                    // The desktop wraps the chat title in the session-actions
                    // menu; the phone puts the same verbs in the title bar's
                    // overflow menu. Surface verbs (open in terminal, new
                    // window, move to project, colours) have no phone side.
                    Divider()
                    Button {
                        renameDraft = session.displayTitle
                        renameTarget = session
                    } label: {
                        Label("重新命名", systemImage: "pencil")
                    }
                    Button {
                        Task { await store.setPinned(session, pinned: !(session.pinned == true)) }
                    } label: {
                        Label(session.pinned == true ? "取消置頂" : "置頂", systemImage: "pin")
                    }
                    Button {
                        Task { await store.setUnread(session, unread: !(session.unread == true)) }
                    } label: {
                        Label(session.unread == true ? "標為已讀" : "標為未讀",
                              systemImage: session.unread == true ? "envelope.open" : "envelope")
                    }
                    Button {
                        SessionClipboard.copy(session.id)
                        flash("已複製對話 ID")
                    } label: {
                        Label("複製 ID", systemImage: "doc.on.doc")
                    }
                    Button {
                        Task {
                            if await store.branchSession(session) {
                                flash("已分支出新的對話")
                            }
                        }
                    } label: {
                        Label("從此處分支", systemImage: "arrow.triangle.branch")
                    }
                    Button {
                        Task {
                            if let url = await local.export(session) {
                                shareURL = url
                                showShare = true
                            }
                        }
                    } label: {
                        Label("匯出", systemImage: "square.and.arrow.up")
                    }
                    Divider()
                    Button {
                        Task { await store.setArchived(session, archived: !(session.archived == true)) }
                    } label: {
                        Label(session.archived == true ? "取消封存" : "封存", systemImage: "archivebox")
                    }
                    Button(role: .destructive) {
                        deleteTarget = session
                    } label: {
                        Label("刪除", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var modelLabel: String {
        // The conversation's own model first — what it is actually running
        // (session.info), not the profile default a new conversation would
        // get — then the profile pick, then the gateway's info, and finally
        // the app's own name. All normalized the desktop's way.
        if let id = store.currentSessionID,
           let live = store.sessionLiveModels[id], !live.model.isEmpty {
            return ModelDisplay.displayName(live.model)
        }
        if let id = store.selectedModelID, !id.isEmpty {
            return ModelDisplay.displayName(id)
        }
        if let model = store.modelInfo?.model {
            return ModelDisplay.displayName(model)
        }
        return "Hermes"
    }

    /// Mirror the gateway's open prompts into the two sheets. A prompt the
    /// backend settled on its own disappears from the queue; a new one raises
    /// its sheet.
    private func sync(_ prompts: [HermesGatewaySocket.ServerRequest]) {
        let live = Set(prompts.map(\.id))
        for request in prompts where request.method == "approval" {
            guard !approvals.requests.contains(where: { $0.promptID == request.id }) else { continue }
            approvals.enqueue(ApprovalRequest(request: request))
            showApprovals = true
        }
        for request in approvals.requests where !live.contains(request.promptID) {
            approvals.remove(promptID: request.promptID)
        }

        if let request = prompts.first(where: { $0.method == "clarify" }), clarify.promptID != request.id {
            clarify.load(promptID: request.id, questions: store.questions(of: request))
            showClarify = true
        }
    }
}

// MARK: - Stranded session

/// The desktop's stranded-session wall (resume-exhausted-overlay.tsx): the
/// resume ran out of retries, so the thread is replaced by an explicit error
/// with the two ways out. The overlay is opaque, which is what hides the
/// composer underneath it exactly as the desktop does.
private struct ResumeExhaustedView: View {
    var sessionID: String
    var onRetry: () -> Void
    var onStartNew: () -> Void

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(Palette.warning)
                Text("無法載入這個對話")
                    .screenTitle(Typo.displaySM)
                    .multilineTextAlignment(.center)
                Text("與這個對話的連線失敗，自動重試已停止。請確認閘道器正在執行，然後重試。")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    wallButton("開始新對話", action: onStartNew)
                    wallButton("重試", action: onRetry)
                }
                .padding(.top, 6)
            }
            .padding(28)
            .frame(maxWidth: 340)
        }
        .accessibilityIdentifier("resume-exhausted-\(sessionID)")
    }

    private func wallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typo.ui.weight(.medium))
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.elevated)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Empty state

private struct ConversationEmptyState: View {
    var accent: Color
    var onPick: (String) -> Void

    private let suggestions: [(String, String, Color)] = [
        ("解釋這個專案的架構", "wand.and.stars", Primitive.blue),
        ("找出記憶體洩漏的來源", "bug.fill", Primitive.red),
        ("把這個函式重構得更清晰", "arrow.triangle.2.circlepath", Primitive.violet),
        ("產生一份測試計畫", "checklist", Primitive.greenDeep),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Primitive.blue.opacity(0.18), Primitive.violet.opacity(0.16)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 84, height: 84)
                        Image(systemName: "sparkles")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(accent)
                    }
                    VStack(spacing: 4) {
                        Text("開始新的對話")
                            .screenTitle(Typo.displaySM)
                        Text("Hermes 會在你的工作區中讀寫檔案、執行工具，並即時回報進度。")
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, 40)

                VStack(spacing: 8) {
                    ForEach(suggestions, id: \.0) { suggestion in
                        Button {
                            onPick(suggestion.0)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: suggestion.1)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(suggestion.2)
                                    .frame(width: 30, height: 30)
                                    .background {
                                        Circle().fill(suggestion.2.opacity(0.12))
                                    }
                                Text(suggestion.0)
                                    .font(Typo.callout)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.left")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background {
                                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                    .fill(Palette.elevated)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }
}
