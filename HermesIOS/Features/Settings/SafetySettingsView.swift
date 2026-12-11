import SwiftUI

/// The safety screen — the desktop's "Safety" page.
///
/// Seven keys (app/settings/constants.ts): how commands that need an
/// explicit approval are handled, the command allowlist, the secret
/// redaction and private-URL switches and the file checkpoints, split into an
/// approvals, a privacy and a checkpoints subpage (config-subpages.ts).
struct SafetySettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    var body: some View {
        List {
            approvalsSection
            privacySection
            checkpointsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("安全性")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    // MARK: - Sections

    private var approvalsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "approvals.mode",
                title: "批准模式",
                subtitle: "Hermes 如何處理需要明確批准的指令。",
                options: approvalModeOptions
            )
            SettingsConfigField(
                store: config,
                path: "approvals.timeout",
                title: "批准逾時",
                subtitle: "批准提示逾時前等待的時間。"
            )
            SettingsConfigField(
                store: config,
                path: "approvals.mcp_reload_confirm",
                title: "確認 MCP 重新載入"
            )
            SettingsConfigListField(
                store: config,
                path: "command_allowlist",
                title: "指令允許清單",
                placeholder: "新增允許的指令"
            )
        } header: {
            SettingsSectionLabel(title: "核准")
        }
    }

    private var privacySection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "security.redact_secrets",
                title: "遮蔽密鑰",
                subtitle: "盡可能從模型可見內容中隱藏偵測到的密鑰。"
            )
            SettingsConfigField(
                store: config,
                path: "security.allow_private_urls",
                title: "允許私有 URL"
            )
        } header: {
            SettingsSectionLabel(title: "隱私與網路")
        }
    }

    private var checkpointsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "checkpoints.enabled",
                title: "檔案檢查點",
                subtitle: "在檔案編輯前建立可回復的快照。"
            )
        } header: {
            SettingsSectionLabel(title: "檢查點")
        }
    }

    /// The desktop's schema-side override applies when the gateway's schema
    /// only says "string" (constants.ts ENUM_OPTIONS); a schema that
    /// declares a select keeps its own options.
    private var approvalModeOptions: [String]? {
        if config.schema?.field("approvals.mode")?.type == "select" { return nil }
        return ["manual", "smart", "off"]
    }
}
