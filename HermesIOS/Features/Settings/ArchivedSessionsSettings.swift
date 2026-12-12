import Foundation
import SwiftUI

// MARK: - The archived list's state

/// The archived conversations the settings page lists.
///
/// The desktop's settings has a page of its own for the archived
/// conversations (apps/desktop/src/app/settings/sessions-settings.tsx:70,
/// `ArchivedSessionsSettings`): it loads every archived conversation, and
/// each row can be restored (`setSessionArchived(id, false)`) or permanently
/// deleted (`deleteSession`, behind a confirmation). The phone's own list
/// also reaches the archived ones through its scope picker; this page is the
/// settings-door version of the same list, with the same two actions.
@MainActor
@Observable
final class ArchivedSessionsSettingsStore {
    /// The archived conversations, in the gateway's order.
    private(set) var sessions: [SessionInfo] = []
    /// A read is in flight.
    private(set) var isLoading = false
    /// The conversation a write is acting on, so its row shows the busy state.
    private(set) var busyID: String?
    /// The last failure, shown as a banner.
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()

    /// Point the client at the server the app is connected to.
    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Load the archived conversations.
    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await client.allProfileSessions(
                limit: 200, archived: "only", profile: "all"
            )
            sessions = page.sessions ?? []
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Restore a conversation (the desktop's unarchive): the row leaves this
    /// list and the conversation returns to the records.
    func unarchive(_ session: SessionInfo) async -> Bool {
        busyID = session.id
        defer { busyID = nil }
        do {
            try await client.mutateSession(id: session.id, body: ["archived": .bool(false)])
            sessions.removeAll { $0.id == session.id }
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    /// Delete a conversation permanently. The confirmation lives in the view;
    /// this is the write behind it (the desktop's deleteSession).
    func remove(_ session: SessionInfo) async -> Bool {
        busyID = session.id
        defer { busyID = nil }
        do {
            try await client.deleteSession(id: session.id)
            sessions.removeAll { $0.id == session.id }
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }
}

// MARK: - The page

/// The settings page of the archived conversations (G6).
struct ArchivedSessionsSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var store = ArchivedSessionsSettingsStore()
    /// The conversation waiting for the permanent-delete confirmation.
    @State private var deleteTarget: SessionInfo?

    var body: some View {
        List {
            if let errorMessage = store.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "無法讀取已封存對話", message: errorMessage)
                        .listRowSeparator(.hidden)
                }
            }
            if store.isLoading && store.sessions.isEmpty {
                Section {
                    ProgressView("正在載入…")
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
            } else if store.sessions.isEmpty {
                Section {
                    EmptyStateView(
                        systemImage: "archivebox",
                        title: "沒有已封存的對話",
                        message: "封存對話會收在這裡；從對話清單的長按選單可以封存一場對話。"
                    )
                }
            } else {
                Section {
                    ForEach(store.sessions) { session in
                        row(session)
                    }
                } header: {
                    SettingsSectionLabel(title: "已封存對話")
                } footer: {
                    Text("取消封存會把對話放回記錄；永久刪除無法復原。")
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("已封存對話")
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .confirmationDialog(
            "永久刪除「\(deleteTarget?.displayTitle ?? "")」？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button("永久刪除", role: .destructive) {
                let target = deleteTarget
                deleteTarget = nil
                if let target {
                    Task { _ = await store.remove(target) }
                }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("刪除後無法復原，這場對話的紀錄會一併移除。")
        }
    }

    /// One archived conversation, with its two actions.
    private func row(_ session: SessionInfo) -> some View {
        let busy = store.busyID == session.id
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.displayTitle)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle(for: session))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                Task { _ = await store.unarchive(session) }
            } label: {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text("取消封存")
                        .font(Typo.caption)
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Primitive.blue)
            .disabled(busy)

            Button {
                deleteTarget = session
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.textTertiary)
            .disabled(busy)
            .accessibilityLabel("永久刪除")
        }
        .padding(.vertical, 4)
    }

    /// The row's second line: the workspace it ran in and its branch, the way
    /// the desktop's archived row shows the workspace leaf.
    private func subtitle(for session: SessionInfo) -> String {
        var parts: [String] = []
        if let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines), !cwd.isEmpty {
            parts.append(cwd.split(separator: "/").last.map(String.init) ?? cwd)
        }
        if let branch = session.gitBranch, !branch.isEmpty {
            parts.append(branch)
        }
        if parts.isEmpty { return "沒有工作目錄紀錄" }
        return parts.joined(separator: " · ")
    }
}
