import SwiftUI
import UIKit

struct ChatHomeView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(AppRouter.self) private var router

    @State private var showModelPicker = false
    @State private var showPreview = false
    @State private var showStatus = false
    @State private var showApprovals = false
    @State private var showClarify = false
    @State private var approvals = ApprovalQueue()
    @State private var clarify = ClarifyModel()
    /// The "/" palette's entries, fetched from the gateway when the prompt
    /// starts with a slash.
    @State private var slashEntries: [SlashCommandEntry]?
    @State private var isSlashLoading = false
    @State private var slashQuery = ""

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
            .safeAreaInset(edge: .bottom) {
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
                    onNewSession: { store.startNewSession() },
                    slashEntries: slashEntries,
                    isSlashLoading: isSlashLoading
                )
            }
            .onChange(of: store.draft) { _, value in
                loadSlashEntries(for: value)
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
                    ForEach(store.turns) { turn in
                        MessageRow(turn: turn, accent: accent)
                            .id(turn.id)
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
                .padding(.top, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.turns.count) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("__bottom__", anchor: .bottom)
                }
            }
            .onChange(of: store.turns.last?.text) { _, _ in
                proxy.scrollTo("__bottom__", anchor: .bottom)
            }
        }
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

    private var currentTitle: String {
        guard let id = store.currentSessionID,
              let session = store.sessions.first(where: { $0.id == id })
        else { return "新對話" }
        return session.displayTitle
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
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var modelLabel: String {
        if let id = store.selectedModelID, !id.isEmpty {
            return id
        }
        if let model = store.modelInfo?.model {
            return model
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
