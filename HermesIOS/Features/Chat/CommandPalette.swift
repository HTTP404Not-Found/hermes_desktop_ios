import Foundation
import SwiftUI

// MARK: - Settings destinations

/// The settings pages the command palette opens directly.
///
/// The desktop's ⌘K palette doubles as a settings search
/// (apps/desktop/src/app/command-palette/settings-destinations.ts): typing in
/// the palette finds the settings pages. The phone's settings are a list of
/// pushes inside the settings tab, so a palette command presents the page as
/// a sheet instead — the same destination through a phone-shaped door. The
/// curated set is the pages a reader reaches for mid-conversation; the rest
/// stay one tap away in the settings tab.
enum CommandPaletteSettingsPage: String, CaseIterable, Identifiable {
    case appearance, chat, model, provider, safety, sessions, workspace, activeProfile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appearance: return "外觀"
        case .chat: return "聊天"
        case .model: return "模型"
        case .provider: return "供應商"
        case .safety: return "安全性"
        case .sessions: return "工作階段"
        case .workspace: return "工作區"
        case .activeProfile: return "目前設定檔"
        }
    }

    var subtitle: String {
        switch self {
        case .appearance: return "強調色、主題與字級"
        case .chat: return "人格、時區、推理區塊與圖片附件"
        case .model: return "主要模型、備援與輔助模型"
        case .provider: return "帳號登入、API 金鑰與自訂端點"
        case .safety: return "命令核准、隱私與檔案檢查點"
        case .sessions: return "新對話的預設工作目錄與自動封存"
        case .workspace: return "工作目錄、儲存庫探索與執行環境"
        case .activeProfile: return "切換代理設定檔"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: return "paintbrush"
        case .chat: return "bubble.left.and.bubble.right"
        case .model: return "cpu"
        case .provider: return "key"
        case .safety: return "checkmark.shield"
        case .sessions: return "clock.arrow.circlepath"
        case .workspace: return "folder"
        case .activeProfile: return "person.crop.circle"
        }
    }

    /// The page itself, for the sheet.
    @ViewBuilder
    var view: some View {
        switch self {
        case .appearance: AppearanceSettingsView()
        case .chat: ChatSettingsView()
        case .model: ModelSettingsView()
        case .provider: ProviderSettingsView()
        case .safety: SafetySettingsView()
        case .sessions: SessionsSettingsView()
        case .workspace: WorkspaceSettingsView()
        case .activeProfile: ActiveProfileSettingsView()
        }
    }
}

// MARK: - The palette

/// The command palette (G2) — the phone's answer to the desktop's ⌘K.
///
/// The desktop's palette is a searchable, grouped list of what the app can do
/// (apps/desktop/src/app/command-palette/index.tsx): new conversations,
/// opening sessions, jumping to projects and settings, running commands. The
/// phone has no keyboard shortcut, so it gets a toolbar button instead, and
/// the command set is the part with a phone shape: start a conversation, open
/// one, and reach the settings pages mid-conversation.
struct CommandPaletteView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var settingsPage: CommandPaletteSettingsPage?

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The settings pages whose title or description matches what was typed.
    private var matchedPages: [CommandPaletteSettingsPage] {
        CommandPaletteSettingsPage.allCases.filter { page in
            trimmedQuery.isEmpty
                || page.title.localizedCaseInsensitiveContains(trimmedQuery)
                || page.subtitle.localizedCaseInsensitiveContains(trimmedQuery)
        }
    }

    /// The conversations whose title or folder matches what was typed. Only
    /// while typing: an empty palette lists actions and settings, not the
    /// whole history.
    private var matchedSessions: [SessionInfo] {
        guard !trimmedQuery.isEmpty else { return [] }
        let found = store.sessions.filter { session in
            session.displayTitle.localizedCaseInsensitiveContains(trimmedQuery)
                || (session.cwd?.localizedCaseInsensitiveContains(trimmedQuery) ?? false)
        }
        return Array(found.prefix(20))
    }

    var body: some View {
        NavigationStack {
            List {
                Section("動作") {
                    Button {
                        dismiss()
                        store.startNewSession()
                        router.selectedTab = .chat
                    } label: {
                        commandRow(
                            systemImage: "plus.bubble",
                            title: "開新對話",
                            subtitle: "在目前的設定檔開始一場新的對話"
                        )
                    }
                }

                if !matchedPages.isEmpty {
                    Section("設定") {
                        ForEach(matchedPages) { page in
                            Button {
                                settingsPage = page
                            } label: {
                                commandRow(
                                    systemImage: page.systemImage,
                                    title: page.title,
                                    subtitle: page.subtitle
                                )
                            }
                        }
                    }
                }

                if !matchedSessions.isEmpty {
                    Section("對話") {
                        ForEach(matchedSessions) { session in
                            Button {
                                let target = session
                                dismiss()
                                router.selectedTab = .chat
                                Task { await store.openSession(target) }
                            } label: {
                                commandRow(
                                    systemImage: "bubble.left",
                                    title: session.displayTitle,
                                    subtitle: session.cwd
                                )
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("命令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .top) {
                // The palette's own search box, the way the desktop's palette
                // opens with the cursor already in the input.
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Palette.textTertiary)
                    TextField("搜尋命令、設定與對話…", text: $query)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space2)
                .background(Palette.canvas)
            }
        }
        .sheet(item: $settingsPage) { page in
            NavigationStack {
                page.view
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { settingsPage = nil }
                        }
                    }
            }
        }
    }

    /// One command row: the mark, the name, and what it does.
    private func commandRow(systemImage: String, title: String, subtitle: String?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
    }
}
