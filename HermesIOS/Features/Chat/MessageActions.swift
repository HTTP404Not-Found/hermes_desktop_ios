import SwiftUI
import UIKit

// MARK: - Message-level actions

/// What a long-press on a transcript row can start.
private enum MessageAction: Equatable {
    case edit
    case regenerate
}

/// The long-press menu a transcript row offers: the phone's face of the
/// desktop's message action bar — edit and copy on a user turn, regenerate,
/// copy and "branch from here" on an assistant reply
/// (user-message.tsx, assistant-message.tsx).
///
/// A deep cut — one that would archive a later user turn — asks first with
/// the wording restore uses (rewind.ts confirmIfDeepCut; the copy is the
/// desktop's own, i18n zh.ts restoreTitle / restoreBody / restoreConfirm).
/// A turn the gateway never numbered has no cut to make: the store resubmits
/// it plainly, so no confirm appears for it.
struct MessageActionMenu: ViewModifier {
    let turn: HermesTurn
    /// The prompt pin the desktop's touch pin button flips; nil when the row
    /// is shown outside a transcript that owns one.
    var promptPin: PromptPinState? = nil

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var editing = false
    @State private var picking = false
    @State private var deepCut: MessageAction?

    private var rowID: Int? { turn.rowID }

    /// The user turn a cut would aim at: a user turn itself, or the newest
    /// user turn before an assistant reply. Resolved by local id so a turn
    /// the gateway never numbered still finds its target — the store then
    /// resubmits plainly instead of cutting.
    private var cutTarget: HermesTurn? {
        guard let index = store.turns.firstIndex(where: { $0.id == turn.id }) else { return nil }
        if turn.role == .user { return store.turns[index] }
        return store.turns[..<index].last(where: { $0.role == .user })
    }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if turn.role == .user, !turn.text.isEmpty {
                    Button {
                        ask(.edit)
                    } label: {
                        Label("編輯", systemImage: "pencil")
                    }
                }
                // The desktop's touch pin button on the prompt flips the
                // global pin (store/prompt-pin.ts); the wording is its own
                // (i18n zh-hant_assistant.ts pinPrompts / unpinPrompts).
                if let promptPin {
                    Button {
                        promptPin.toggle()
                    } label: {
                        Label(
                            promptPin.pinned ? "取消固定提示" : "固定提示",
                            systemImage: promptPin.pinned ? "pin.slash" : "pin"
                        )
                    }
                }
                if turn.role == .assistant, !turn.text.isEmpty {
                    Button {
                        ask(.regenerate)
                    } label: {
                        Label("重生成", systemImage: "arrow.clockwise")
                    }
                }
                if !turn.plainText.isEmpty {
                    Button {
                        UIPasteboard.general.string = turn.plainText
                    } label: {
                        Label("複製", systemImage: "doc.on.doc")
                    }
                }
                // The picker is the desktop's opt-in: off by default, and
                // the appearance screen owns the switch (store/reactions-enabled.ts).
                if settings.reactionsEnabled {
                    Button {
                        picking = true
                    } label: {
                        Label("加入回應", systemImage: "face.smiling")
                    }
                }
                // A branch copies rows through a durable id; a turn the
                // gateway never numbered has none, and the desktop refuses
                // it the same way (canonical-protocol.ts branchBoundary).
                if let rowID {
                    Button {
                        Task { await store.branchFromTurn(rowID: rowID) }
                    } label: {
                        Label("從此處分支", systemImage: "arrow.triangle.branch")
                    }
                }
            }
            .confirmationDialog(
                "恢復到此檢查點？",
                isPresented: Binding(
                    get: { deepCut != nil },
                    set: { if !$0 { deepCut = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("恢復並重新執行", role: .destructive) {
                    if let deepCut {
                        self.deepCut = nil
                        run(deepCut)
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此提示之後的所有訊息將從對話中移除，並從此處重新運行該提示。")
            }
            .sheet(isPresented: $editing) {
                MessageEditSheet(turn: turn)
            }
            .sheet(isPresented: $picking) {
                ReactionPickerSheet(turn: turn)
            }
    }

    /// Run an action, asking first when a durable cut would archive later
    /// turns. Without a durable row there is no cut, so nothing to ask.
    private func ask(_ action: MessageAction) {
        guard let target = cutTarget, target.rowID != nil,
              store.hasUserTurnsAfter(turnID: target.id) else {
            run(action)
            return
        }
        deepCut = action
    }

    private func run(_ action: MessageAction) {
        switch action {
        case .edit:
            editing = true
        case .regenerate:
            Task { await store.regenerateTurn(turnID: turn.id) }
        }
    }
}

// MARK: - Edit sheet

/// The edit composer a user turn opens. The desktop swaps the bubble for a
/// composer holding the same text (user-message.tsx); the phone uses a sheet
/// over the transcript, and the edit goes out as a fenced rewind plus a
/// resend — or a plain resubmit for a turn the gateway never numbered
/// (store editTurn).
struct MessageEditSheet: View {
    let turn: HermesTurn

    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(turn: HermesTurn) {
        self.turn = turn
        _text = State(initialValue: turn.text)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(12)
                    .frame(minHeight: 160)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                            .fill(Palette.stage)
                            .overlay {
                                RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                            }
                    }
                    .padding(16)

                Spacer(minLength: 0)
            }
            .navigationTitle("編輯訊息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("送出") {
                        let newText = trimmed
                        let turnID = turn.id
                        dismiss()
                        Task { await store.editTurn(turnID: turnID, newText: newText) }
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
        }
    }
}

// MARK: - Reactions

/// The reaction chips a message shows: one per emoji, counted over authors.
/// Tapping a chip toggles the phone user's reaction on that emoji — the
/// gateway's tapback adds it, or retracts it when the user already placed
/// it (persistence/conversation/messages.py set_reaction). The display is
/// never gated on the picker switch: turning the picker off keeps existing
/// reactions visible (store/reactions-enabled.ts).
struct ReactionBadges: View {
    let reactions: [HermesReaction]
    let onToggle: (String) -> Void

    private struct Group: Identifiable {
        var id: String { emoji }
        let emoji: String
        var count: Int
        var mine: Bool
    }

    private var groups: [Group] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        var mine: Set<String> = []
        for reaction in reactions {
            if counts[reaction.emoji] == nil { order.append(reaction.emoji) }
            counts[reaction.emoji, default: 0] += 1
            if reaction.author == "user" { mine.insert(reaction.emoji) }
        }
        return order.map { emoji in
            Group(emoji: emoji, count: counts[emoji] ?? 0, mine: mine.contains(emoji))
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(groups) { group in
                Button {
                    onToggle(group.emoji)
                } label: {
                    Text(group.count > 1 ? "\(group.emoji) \(group.count)" : group.emoji)
                        .font(.system(size: 13))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background {
                            Capsule().fill(group.mine ? Primitive.blue.opacity(0.18) : Palette.fill8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(group.emoji) 回應\(group.count > 1 ? " \(group.count) 個" : "")")
            }
        }
    }
}

/// The quick reaction picker: the six the desktop offers first
/// (apps/desktop/src/store/reactions.ts QUICK_REACTIONS). The full emoji
/// catalogue behind the desktop's "+" needs a bundled emoji database; the
/// phone's picker stays on the quick row (a documented difference).
struct ReactionPickerSheet: View {
    let turn: HermesTurn

    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    static let quick: [String] = ["❤️", "👍", "👎", "😂", "‼️", "❓"]

    var body: some View {
        VStack(spacing: 16) {
            Text("加入回應")
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                ForEach(Self.quick, id: \.self) { emoji in
                    Button {
                        let turnID = turn.id
                        dismiss()
                        Task { await store.reactToMessage(turnID: turnID, emoji: emoji) }
                    } label: {
                        Text(emoji).font(.system(size: 28))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回應 \(emoji)")
                }
            }

            Text("再點一次同一個表情即收回。")
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(20)
    }
}
