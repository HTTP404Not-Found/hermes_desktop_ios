import Observation
import SwiftUI

// MARK: - Models

/// A message waiting behind the running turn.
struct QueuedMessage: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var text: String
    var attachmentCount: Int = 0
    var createdAt: Date = Date()
    /// The desktop marks a queued row that is currently being edited in the
    /// composer, so the user can see where the message went.
    var isEditing: Bool = false
}

/// A prompt that was lost — the turn it belonged to died before it could run.
struct LostTurn: Identifiable, Hashable {
    var id: String = UUID().uuidString
    var text: String
    var reason: String
}

/// The FIFO of messages waiting behind a running turn.
@Observable
final class ComposerQueueModel {
    var entries: [QueuedMessage] = []
    var lostTurn: LostTurn?
    /// The desktop parks the queue when the turn is explicitly stopped.
    var isPaused: Bool = false
    var isLoading: Bool = false
    var errorMessage: String?
    var editingID: String?

    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    func beginEditing(_ entry: QueuedMessage) {
        editingID = entry.id
    }

    func endEditing() {
        editingID = nil
    }

    func remove(_ entry: QueuedMessage) {
        entries.removeAll { $0.id == entry.id }
        if editingID == entry.id { editingID = nil }
    }

    func moveToFront(_ entry: QueuedMessage) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
    }
}

// MARK: - Sheet

/// The messages stacked up behind the running turn.
///
/// Present it with `.sheet { ComposerQueueSheet(queue: queue) }` — on a phone
/// it wants a medium detent so the composer stays visible underneath.
struct ComposerQueueSheet: View {
    @State private var localQueue = ComposerQueueModel()

    var queue: ComposerQueueModel?
    var onEdit: (QueuedMessage) -> Void = { _ in }
    var onSendNow: (QueuedMessage) -> Void = { _ in }
    var onDelete: (QueuedMessage) -> Void = { _ in }
    var onDiscardLostTurn: (LostTurn) -> Void = { _ in }

    var body: some View {
        ComposerQueueBody(
            queue: queue ?? localQueue,
            onEdit: onEdit,
            onSendNow: onSendNow,
            onDelete: onDelete,
            onDiscardLostTurn: onDiscardLostTurn
        )
    }
}

// MARK: - Body

private struct ComposerQueueBody: View {
    @Bindable var queue: ComposerQueueModel

    var onEdit: (QueuedMessage) -> Void
    var onSendNow: (QueuedMessage) -> Void
    var onDelete: (QueuedMessage) -> Void
    var onDiscardLostTurn: (LostTurn) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let error = queue.errorMessage {
                    InlineBanner(kind: .error, title: "操作失敗", message: error)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if queue.isPaused {
                    InlineBanner(
                        kind: .warning,
                        title: "排隊已暫停",
                        message: "回合已經停止，排隊中的訊息不會自動送出。"
                    )
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if let lost = queue.lostTurn {
                    lostTurnSection(lost)
                }

                sectionHeader

                if queue.isLoading {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在讀取排隊…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                } else if queue.isEmpty {
                    emptyState
                } else {
                    ForEach(queue.entries) { entry in
                        queueRow(entry)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    delete(entry)
                                } label: {
                                    Label("刪除", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button {
                                    sendNow(entry)
                                } label: {
                                    Label("立即送出", systemImage: "paperplane.fill")
                                }
                                .tint(Primitive.blue)
                            }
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

    private var sectionHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("已排隊 (\(queue.count))")
                .sectionLabel()
            Spacer(minLength: 8)
            if queue.count > 0 {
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
                onDiscardLostTurn(lost)
                queue.lostTurn = nil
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

    private func queueRow(_ entry: QueuedMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.text)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        if entry.attachmentCount > 0 {
                            TagPill(
                                text: "\(entry.attachmentCount) 個附件",
                                systemImage: "paperclip",
                                tint: Palette.textSecondary
                            )
                        }
                        if entry.isEditing {
                            TagPill(
                                text: "正在編輯中",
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

                Button {
                    sendNow(entry)
                } label: {
                    Label("立即送出", systemImage: "paperplane.fill")
                        .font(Typo.micro)
                        .foregroundStyle(Primitive.blue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Primitive.blue.opacity(0.12))
                        }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                Button {
                    delete(entry)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.danger)
                        .frame(width: 34, height: 30)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Palette.danger.opacity(0.10))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刪除這則訊息")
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
            Button {
                sendNow(entry)
            } label: {
                Label("立即送出", systemImage: "paperplane.fill")
            }
            Button(role: .destructive) {
                delete(entry)
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "tray",
            title: "沒有排隊的訊息",
            message: "當你在一個回合進行中送出訊息，它們會排在這裡等待。"
        )
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    // MARK: Actions

    private func edit(_ entry: QueuedMessage) {
        queue.beginEditing(entry)
        onEdit(entry)
    }

    private func sendNow(_ entry: QueuedMessage) {
        onSendNow(entry)
        queue.moveToFront(entry)
    }

    private func delete(_ entry: QueuedMessage) {
        onDelete(entry)
        queue.remove(entry)
    }
}
