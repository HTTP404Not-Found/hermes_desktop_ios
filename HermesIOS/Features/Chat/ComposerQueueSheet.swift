import Observation
import SwiftUI

// MARK: - Models

/// A message waiting behind the running turn.
///
/// The desktop's row is a `QueuedPromptEntry`
/// (apps/desktop/src/store/composer-queue.ts), keyed by the admission id the
/// gateway hands back. The phone keeps only the text
/// (HermesStore.queuedPrompts, HermesStore.swift:137-142), so a row here is
/// identified by its text and its place among texts that read the same.
struct QueuedMessage: Identifiable, Hashable {
    var id: String
    var text: String
    /// The desktop's row carries the attachments that ride the queued turn
    /// (queue-panel.tsx:77). The phone queues text only
    /// (HermesStore.swift:2233-2237), so this stays empty.
    var attachmentCount: Int = 0
    /// The desktop marks the queued row that is currently being edited in the
    /// composer, so the user can see where the message went.
    var isEditing: Bool = false
}

/// A prompt that was lost — the turn it belonged to died before it could run.
///
/// The desktop's lost turn is a server row the owner recovered as `unknown`
/// (queue-panel.tsx:87-89); the phone has no server fanout yet, so nothing
/// fills this in until the store can read the gateway's queue.
struct LostTurn: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var text: String
    var reason: String
}

/// The panel's own state: what the mirror cannot say.
@Observable
final class ComposerQueueModel {
    var lostTurn: LostTurn?
    /// The desktop parks the queue when the turn is explicitly stopped
    /// (use-composer-queue.ts:160-164). The phone's stop does not ask the
    /// gateway to hold its queue (HermesStore.swift:1474-1478), so this stays
    /// false until the store sends `hold_queue`.
    var isPaused: Bool = false
    var errorMessage: String?
    /// A warning the panel shows on top of the list.
    var notice: String?
    /// The row the composer is editing right now.
    var editingID: String?

    func beginEditing(_ entry: QueuedMessage) {
        editingID = entry.id
    }

    func endEditing() {
        editingID = nil
    }
}

// MARK: - Sheet

/// The messages stacked up behind the running turn.
///
/// The desktop keeps this list in the composer's status stack
/// (apps/desktop/src/app/chat/composer/index.tsx:1459-1471 →
/// queue-slot.tsx:71-157 → queue-panel.tsx). The phone puts it in a sheet over
/// the composer: the composer shows the count and the head prompt, this sheet
/// shows every queued message.
///
/// Present it with `.sheet { ComposerQueueSheet() }` — on a phone it wants a
/// medium detent so the composer stays visible underneath.
struct ComposerQueueSheet: View {
    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var model = ComposerQueueModel()
    /// The rows whose preview is expanded (the desktop's `expandedIds`,
    /// queue-panel.tsx:55-69).
    @State private var expandedIDs: Set<String> = []
    /// The row the composer took back, so the composer can say so.
    var onEdit: (QueuedMessage) -> Void = { _ in }

    /// The phone's mirror of the gateway's queue, oldest first.
    ///
    /// The mirror is a flat list of texts (HermesStore.queuedPrompts), so a
    /// row's identity is its text and its place among texts that read the
    /// same: the desktop keys rows by the admission id the gateway hands back
    /// (use-composer-queue.ts:212-230) and the phone keeps none.
    private var entries: [QueuedMessage] {
        var seen: [String: Int] = [:]
        return store.queuedPrompts.map { text in
            let occurrence = seen[text, default: 0]
            seen[text] = occurrence + 1
            return QueuedMessage(id: "\(occurrence)-\(text)", text: text)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = model.errorMessage {
                    InlineBanner(kind: .error, title: "操作失敗", message: error)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if let notice = model.notice {
                    InlineBanner(kind: .warning, title: "注意", message: notice)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                // The gateway is away: the mirror may be behind the queue.
                if !store.isSocketConnected && !store.queuedPrompts.isEmpty {
                    InlineBanner(
                        kind: .warning,
                        title: "閘道器連線已中斷",
                        message: "佇列清單可能不是最新的。"
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if model.isPaused {
                    InlineBanner(
                        kind: .warning,
                        title: "排隊已暫停",
                        message: "回合已經停止，排隊中的訊息不會自動送出。"
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if let lost = model.lostTurn {
                    lostTurnSection(lost)
                }

                sectionHeader

                if store.queuedPrompts.isEmpty && !store.isSocketConnected {
                    loadingState
                } else if entries.isEmpty {
                    emptyState
                } else {
                    ForEach(entries) { entry in
                        queueRow(entry)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Palette.canvas)
            .listRowSeparatorTint(Palette.separator)
            .navigationTitle("已排隊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                        .font(Typo.ui)
                }
            }
        }
    }

    // MARK: Pieces

    /// The desktop's section header: the count of what is waiting
    /// (`queued(count)` = "N 個排隊中", i18n/zh-hant_chat.ts:146) and the
    /// paused wording beside it (`queuedPaused`, zh-hant_chat.ts:147).
    private var sectionHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("已排隊 (\(entries.count))")
                .sectionLabel()
            Spacer(minLength: 8)
            if !entries.isEmpty {
                Text("依序送出")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private func lostTurnSection(_ lost: LostTurn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                IconTile(
                    systemImage: "exclamationmark.triangle.fill",
                    colors: [Palette.warning, Palette.danger.opacity(0.7)],
                    size: 32
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("有一則訊息遺失了")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text(lost.reason)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Text(lost.text)
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(4)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.sunken)
                }

            PrimaryButton(
                title: "丟棄",
                systemImage: "trash",
                accent: Palette.danger
            ) {
                model.lostTurn = nil
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .fill(Palette.elevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .strokeBorder(Palette.warning.opacity(0.35), lineWidth: Metrics.hairline)
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 8, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// One queued message.
    ///
    /// The desktop's row is a `StatusRow`: a comment glyph, the preview text
    /// clamped to two lines, the attachment and editing notes underneath, and
    /// the expand / edit / send / delete actions on the trailing side
    /// (queue-panel.tsx:94-163). The phone shows the same content in a card.
    private func queueRow(_ entry: QueuedMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 18, height: 18)

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.text)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(isExpanded(entry) ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        if entry.attachmentCount > 0 {
                            TagPill(
                                text: "\(entry.attachmentCount) 個附件",
                                systemImage: "paperclip",
                                tint: Palette.textSecondary
                            )
                        }
                        if model.editingID == entry.id {
                            TagPill(
                                text: "在輸入框中編輯",
                                systemImage: "pencil",
                                tint: Primitive.blue
                            )
                        }
                        Spacer(minLength: 0)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                // A long preview may still hide part of it — the desktop
                // offers an in-place expand/collapse (#45664, queue-panel.tsx:39).
                if canExpand(entry) {
                    Button {
                        toggleExpanded(entry)
                    } label: {
                        Label(
                            isExpanded(entry) ? "收起" : "展開",
                            systemImage: "chevron.down"
                        )
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Palette.fill8)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    edit(entry)
                } label: {
                    Label("編輯", systemImage: "pencil")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Palette.fill8)
                        }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.elevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
        .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .contextMenu {
            Button {
                edit(entry)
            } label: {
                Label("移到輸入列編輯", systemImage: "pencil")
            }
        }
    }

    private var loadingState: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在連接閘道器…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "tray",
            title: "沒有排隊的訊息",
            // The phone queues through its own slash command
            // (HermesStore.queueTurn, HermesStore.swift:2208-2222); the
            // desktop queues from the composer while a turn runs
            // (busy-submit-state.ts:44-49).
            message: "用 /queue 指令排入的訊息會排在這裡，等這一輪結束後依序送出。"
        )
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    // MARK: Actions

    /// Bring a queued message back into the composer.
    ///
    /// The desktop's `beginQueuedEdit` loads the entry into the composer and
    /// keeps the edit open until it is saved or cancelled
    /// (use-composer-queue.ts:212-230). The phone can only do the first half:
    /// the queued copy lives in the gateway's FIFO and the phone keeps no
    /// admission id to replace it (`prompt.replace_queued`,
    /// discard-lost-prompt.ts:80-94), so the text comes back as a copy — the
    /// queued copy still runs when the turn ends.
    private func edit(_ entry: QueuedMessage) {
        store.draft = entry.text
        model.beginEditing(entry)
        model.notice = "已帶回輸入框。閘道器裡排隊的那一份仍會在回合結束後送出。"
        onEdit(entry)
    }

    /// A preview long enough (or multiline enough) that two lines may still
    /// hide part of it — the desktop offers an expand/collapse then
    /// (queue-panel.tsx:39).
    private func canExpand(_ entry: QueuedMessage) -> Bool {
        entry.text.count > 140 || entry.text.contains("\n")
    }

    private func isExpanded(_ entry: QueuedMessage) -> Bool {
        expandedIDs.contains(entry.id)
    }

    private func toggleExpanded(_ entry: QueuedMessage) {
        if expandedIDs.contains(entry.id) {
            expandedIDs.remove(entry.id)
        } else {
            expandedIDs.insert(entry.id)
        }
    }
}
