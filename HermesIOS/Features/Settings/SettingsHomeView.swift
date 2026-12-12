import SwiftUI

/// One settings area the home list pushes.
private struct SettingsEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    /// The words the search matches on besides the title.
    let keywords: [String]
}

/// The settings root.
///
/// The desktop's settings overlay is a searchable list of sections; on a phone
/// that list is the root of the tab and every section is a push. Keyboard
/// shortcuts and the desktop window's own settings have no phone equivalent and
/// are not listed here.
struct SettingsHomeView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var query = ""

    private struct Group: Identifiable {
        let id: String
        let title: String
        let entries: [SettingsEntry]
    }

    private static let groups: [Group] = [
        Group(id: "connection", title: "連線", entries: [
            SettingsEntry(
                id: "connection", title: "連線", subtitle: "伺服器位址、金鑰與區網存取",
                systemImage: "network", tint: Primitive.blue,
                keywords: ["伺服器", "gateway", "url", "金鑰", "區網", "web access"]
            ),
            SettingsEntry(
                id: "providers", title: "供應商", subtitle: "帳號登入、API 金鑰與自訂端點",
                systemImage: "person.badge.key", tint: Primitive.violet,
                keywords: ["oauth", "api key", "金鑰", "端點", "endpoint", "登入", "account"]
            ),
        ]),
        Group(id: "agent", title: "代理", entries: [
            SettingsEntry(
                id: "appearance", title: "外觀", subtitle: "強調色、主題與字級",
                systemImage: "paintpalette.fill", tint: Primitive.pink,
                keywords: ["accent", "主題", "theme", "字型", "深色", "淺色"]
            ),
            SettingsEntry(
                id: "chat", title: "聊天", subtitle: "人格、時區、推理區塊與圖片附件",
                systemImage: "message.circle.fill", tint: Primitive.violet,
                keywords: ["chat", "人格", "personality", "時區", "timezone", "推理", "reasoning", "附件"]
            ),
            SettingsEntry(
                id: "resume", title: "上次對話", subtitle: "啟動時回到上一場對話",
                systemImage: "arrow.uturn.backward.circle.fill", tint: Primitive.greenDeep,
                keywords: ["resume", "繼續", "上次", "restore", "對話", "session", "啟動", "冷啟動"]
            ),
            SettingsEntry(
                id: "model", title: "模型", subtitle: "主要模型、備援與輔助模型",
                systemImage: "cube.fill", tint: Primitive.cyan,
                keywords: ["model", "推理", "reasoning", "context", "備援", "fallback"]
            ),
            SettingsEntry(
                id: "voice", title: "語音", subtitle: "語音對話、語音輸入與語音輸出",
                systemImage: "waveform", tint: Primitive.orangeDeep,
                keywords: ["voice", "tts", "stt", "語音辨識", "朗讀"]
            ),
            SettingsEntry(
                id: "memory", title: "記憶", subtitle: "長期記憶、外部記憶與壓縮",
                systemImage: "brain.head.profile", tint: Primitive.greenDeep,
                keywords: ["memory", "記憶", "context", "compression", "curator"]
            ),
            SettingsEntry(
                id: "delegation", title: "委派", subtitle: "子代理的後端、模型與設定檔路由",
                systemImage: "person.2.badge.gearshape.fill", tint: Primitive.blueInkDark,
                keywords: ["delegation", "subagent", "子代理", "routing"]
            ),
            SettingsEntry(
                id: "activeProfile", title: "目前設定檔", subtitle: "切換代理設定檔",
                systemImage: "person.crop.circle.badge.checkmark", tint: Primitive.violet,
                keywords: ["profile", "設定檔", "代理", "agent", "切換", "switch"]
            ),
            SettingsEntry(
                id: "workspace", title: "工作區", subtitle: "工作目錄、儲存庫探索與執行環境",
                systemImage: "folder.fill", tint: Primitive.mintDeep,
                keywords: ["workspace", "工作目錄", "cwd", "repo", "掃描", "scan", "shell", "執行"]
            ),
            SettingsEntry(
                id: "browser", title: "瀏覽器", subtitle: "瀏覽器設定檔與私人網址",
                systemImage: "globe", tint: Primitive.blue,
                keywords: ["browser", "瀏覽器", "chrome", "私人網址", "private url"]
            ),
            SettingsEntry(
                id: "safety", title: "安全性", subtitle: "命令核准、隱私與檔案檢查點",
                systemImage: "lock.shield.fill", tint: Primitive.orangeDeep,
                keywords: ["safety", "安全性", "核准", "approval", "允許清單", "allowlist", "隱私", "privacy", "密鑰", "檢查點", "checkpoint"]
            ),
            SettingsEntry(
                id: "sessions", title: "工作階段", subtitle: "新對話的預設工作目錄與自動封存",
                systemImage: "folder.badge.gearshape.fill", tint: Primitive.mintDeep,
                keywords: ["sessions", "工作階段", "預設工作目錄", "cwd", "workspace", "資料夾", "folder", "自動封存", "archive", "保留"]
            ),
            SettingsEntry(
                id: "vault", title: "憑證保險庫", subtitle: "網站登入、付款與地址的加密保存",
                systemImage: "key.fill", tint: Primitive.blueInkDark,
                keywords: ["vault", "保險庫", "憑證", "credential", "bitwarden", "1password", "密碼", "付款", "地址", "login", "payment", "address"]
            ),
        ]),
        Group(id: "system", title: "系統", entries: [
            SettingsEntry(
                id: "notifications", title: "通知", subtitle: "桌面通知、完成提示音與通知權限",
                systemImage: "bell.badge.fill", tint: Primitive.blue,
                keywords: ["通知", "notification", "聲音", "sound", "提示音", "bell", "桌面通知", "核准", "approval"]
            ),
            SettingsEntry(
                id: "plugins", title: "外掛", subtitle: "已安裝外掛與它們的設定頁",
                systemImage: "puzzlepiece.extension.fill", tint: Primitive.violet,
                keywords: ["plugin", "外掛", "plugin settings"]
            ),
            SettingsEntry(
                id: "billing", title: "用量", subtitle: "方案額度、權杖與花費",
                systemImage: "chart.bar.fill", tint: Primitive.greenDeep,
                keywords: ["billing", "usage", "plan", "額度", "token", "cost"]
            ),
            SettingsEntry(
                id: "advanced", title: "進階", subtitle: "代理限制、工具、終端與設定檔轉移",
                systemImage: "slider.horizontal.3", tint: Primitive.orangeDeep,
                keywords: ["advanced", "限制", "limits", "toolsets", "終端", "terminal", "匯出", "匯入"]
            ),
            SettingsEntry(
                id: "diagnostics", title: "診斷", subtitle: "閘道狀態、日誌與維護動作",
                systemImage: "stethoscope", tint: Primitive.red,
                keywords: ["diagnostics", "logs", "日誌", "doctor", "維護"]
            ),
            SettingsEntry(
                id: "about", title: "關於", subtitle: "版本、安裝方式與連結",
                systemImage: "info.circle.fill", tint: Palette.textSecondary,
                keywords: ["about", "version", "版本", "sha", "更新"]
            ),
        ]),
    ]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The groups that still have a row matching the search.
    private var visibleGroups: [Group] {
        guard !trimmedQuery.isEmpty else { return Self.groups }
        return Self.groups.compactMap { group in
            let matched = group.entries.filter { matches($0) }
            return matched.isEmpty ? nil : Group(id: group.id, title: group.title, entries: matched)
        }
    }

    private func matches(_ entry: SettingsEntry) -> Bool {
        let needle = trimmedQuery.lowercased()
        if entry.title.lowercased().contains(needle) { return true }
        if entry.subtitle.lowercased().contains(needle) { return true }
        return entry.keywords.contains { $0.lowercased().contains(needle) }
    }

    var body: some View {
        List {
            connectionSection
            ForEach(visibleGroups) { group in
                Section {
                    ForEach(group.entries) { entry in
                        link(for: entry)
                    }
                } header: {
                    SettingsSectionLabel(title: group.title)
                }
            }
            if visibleGroups.isEmpty {
                Section {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "找不到設定",
                        message: "換個關鍵字試試。"
                    )
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "搜尋設定")
        .navigationTitle("設定")
    }

    /// The live connection, above the list: the phone's own state belongs in
    /// front of the settings that change it.
    @ViewBuilder
    private var connectionSection: some View {
        if trimmedQuery.isEmpty {
            Section {
                SettingsValueRow(
                    title: "伺服器",
                    value: settings.serverURL.isEmpty ? "尚未設定" : settings.serverURL,
                    systemImage: "server.rack",
                    tint: Primitive.blue
                )
                SettingsValueRow(
                    title: "連線狀態",
                    value: connectionLabel,
                    systemImage: "bolt.horizontal.circle.fill",
                    tint: connectionTint
                )
            } header: {
                SettingsSectionLabel(title: "目前連線")
            }
        }
    }

    private var connectionLabel: String {
        switch store.connection {
        case .unconfigured: return "尚未設定"
        case .connecting: return "連線中"
        case .connected: return "已連線"
        case .needsSignIn: return "需要登入"
        case .failed: return "連線失敗"
        }
    }

    private var connectionTint: Color {
        switch store.connection {
        case .unconfigured: return Palette.textTertiary
        case .connecting: return Primitive.blue
        case .connected: return Primitive.greenDeep
        case .needsSignIn: return Palette.badgeAmber
        case .failed: return Palette.danger
        }
    }

    @ViewBuilder
    private func link(for entry: SettingsEntry) -> some View {
        switch entry.id {
        case "connection":
            NavigationLink { ConnectionSettingsView() } label: { row(entry) }
        case "appearance":
            NavigationLink { AppearanceSettingsView() } label: { row(entry) }
        case "chat":
            NavigationLink { ChatSettingsView() } label: { row(entry) }
        case "resume":
            NavigationLink { ResumeLastSessionSettingsView() } label: { row(entry) }
        case "activeProfile":
            NavigationLink { ActiveProfileSettingsView() } label: { row(entry) }
        case "model":
            NavigationLink { ModelSettingsView() } label: { row(entry) }
        case "providers":
            NavigationLink { ProviderSettingsView() } label: { row(entry) }
        case "voice":
            NavigationLink { VoiceSettingsView() } label: { row(entry) }
        case "memory":
            NavigationLink { MemorySettingsView() } label: { row(entry) }
        case "delegation":
            NavigationLink { DelegationSettingsView() } label: { row(entry) }
        case "workspace":
            NavigationLink { WorkspaceSettingsView() } label: { row(entry) }
        case "browser":
            NavigationLink { BrowserSettingsView() } label: { row(entry) }
        case "safety":
            NavigationLink { SafetySettingsView() } label: { row(entry) }
        case "sessions":
            NavigationLink { SessionsSettingsView() } label: { row(entry) }
        case "vault":
            NavigationLink { VaultSettingsView() } label: { row(entry) }
        case "notifications":
            NavigationLink { NotificationSettingsView() } label: { row(entry) }
        case "plugins":
            NavigationLink { PluginsSettingsView() } label: { row(entry) }
        case "billing":
            NavigationLink { BillingSettingsView() } label: { row(entry) }
        case "advanced":
            NavigationLink { AdvancedSettingsView() } label: { row(entry) }
        case "diagnostics":
            NavigationLink { DiagnosticsView() } label: { row(entry) }
        default:
            NavigationLink { AboutView() } label: { row(entry) }
        }
    }

    private func row(_ entry: SettingsEntry) -> some View {
        SettingsRow(
            systemImage: entry.systemImage,
            title: entry.title,
            subtitle: entry.subtitle,
            tint: entry.tint
        )
    }
}
