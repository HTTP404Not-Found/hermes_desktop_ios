import SwiftUI

/// The results of scheduled jobs that are waiting for the user.
///
/// The desktop's inbox is one flat list of runs; a phone groups the runs by
/// the routine that produced them, because that is the question the page is
/// really asking — which of my schedules has news for me.
struct InboxView: View {

    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var hermes
    @Environment(AppRouter.self) private var router

    @State private var store = InboxStore()

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("收件匣")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.load() }
        .task {
            await store.configure(with: settings)
            await store.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        AutoPlaceholder(
            isLoading: store.isLoading,
            isEmpty: store.groups.isEmpty,
            errorMessage: store.errorMessage,
            emptySystemImage: "tray.fill",
            emptyTitle: "收件匣是空的",
            emptyMessage: "排程產生的結果會出現在這裡，等你處理。",
            onRetry: { Task { await store.load() } }
        ) {
            inboxList
        }
    }

    private var inboxList: some View {
        List {
            ForEach(store.groups) { group in
                Section {
                    ForEach(group.items) { item in
                        row(item)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(group.routine.name)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                            .textCase(.uppercase)
                            .tracking(0.6)
                        Spacer()
                        Text("\(group.items.count)")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }

    private func row(_ item: AutoInboxItem) -> some View {
        Button {
            Task {
                await open(item)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Circle()
                    .fill(item.unread ? Primitive.blue : Color.clear)
                    .frame(width: 7, height: 7)
                    .padding(.top, 8)
                    .accessibilityLabel(item.unread ? "未讀" : "")

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.jobName)
                            .font(Typo.body.weight(item.unread ? .semibold : .regular))
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                        if item.running {
                            StatusChip(text: "執行中", kind: .running)
                        }
                        Spacer(minLength: 4)
                        Text(AutoClock.age(for: item.deliveredAt))
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                            .lineLimit(1)
                    }

                    if item.preview.isEmpty {
                        Text("（沒有預覽內容）")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                            .lineLimit(2)
                    } else {
                        Text(item.preview)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(3)
                    }
                }
            }
            .contentShape(Rectangle())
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
            Button {
                Task { await store.markRead(item) }
            } label: {
                Label("標為已讀", systemImage: "envelope.open")
            }
            .tint(Primitive.blue)
        }
    }

    /// Opens the run's conversation in the chat tab.
    private func open(_ item: AutoInboxItem) async {
        await store.markRead(item)
        guard let session = try? await store.session(id: item.sessionID) else { return }
        await hermes.openSession(session)
        router.selectedTab = .chat
    }
}
