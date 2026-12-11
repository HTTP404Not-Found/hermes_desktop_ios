import SwiftUI

/// The full-screen switcher — the desktop's `/resume`, `/sessions` and
/// `/switch`.
///
/// On the desktop it is a command palette floating over the chat. On a phone
/// it becomes a sheet with a search field and a list you can thumb through.
struct SessionPickerView: View {

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var searchResults: [SessionSearchResult] = []
    @State private var isSearching = false

    private var accent: Color { settings.accent.fill }

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.canvas.ignoresSafeArea()
                content
            }
            .navigationTitle("切換對話")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋對話")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
            .task(id: query) { await runSearch() }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.sessions.isEmpty && searchResults.isEmpty && !isSearching {
            EmptyStateView(
                systemImage: "clock.arrow.circlepath",
                title: "尚無可切換的對話",
                message: "這台機器上的 Hermes 還沒有記錄任何對話。"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            EmptyStateView(
                systemImage: "magnifyingglass",
                title: "找不到符合的對話",
                message: "試試其他關鍵字。",
                actionTitle: "清除搜尋",
                action: { query = "" }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            list
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(items) { item in
                    row(item)
                }
            } header: {
                Text(query.isEmpty ? "最近的對話" : "搜尋結果")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay(alignment: .topTrailing) {
            if isSearching {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, Metrics.space4)
                    .padding(.top, Metrics.space2)
            }
        }
    }

    private func row(_ item: SessionListItem) -> some View {
        Button {
            Task {
                // The conversation is on screen from here on: its
                // background-finished marker retires.
                SessionFinishedUnreadStore.shared.clear(session: item.session)
                await store.openSession(item.session)
                dismiss()
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.textTertiary)
                    .padding(.top, 3)

                SessionRowView(
                    item: item,
                    accent: accent,
                    showsCheck: store.currentSessionID == item.id
                )
            }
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
    }

    // MARK: - Data

    private var items: [SessionListItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return store.sessions.map {
                SessionListItem(session: $0, failureStreak: 0)
            }
        }
        if !searchResults.isEmpty {
            return searchResults.map { result in
                let known = store.sessions.first { $0.id == result.sessionID }
                return SessionListItem(result: result, known: known, failureStreak: 0)
            }
        }
        let lowered = trimmed.lowercased()
        return store.sessions
            .filter {
                $0.displayTitle.lowercased().contains(lowered)
                    || ($0.preview ?? "").lowercased().contains(lowered)
            }
            .map { SessionListItem(session: $0, failureStreak: 0) }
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
}
