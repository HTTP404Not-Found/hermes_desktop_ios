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
    @State private var yoloNotice: String?

    var body: some View {
        List {
            yoloSection
            approvalsSection
            privacySection
            checkpointsSection
            if let yoloNotice {
                Section {
                    InlineBanner(kind: .success, title: yoloNotice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let error = config.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "無法切換 YOLO", message: error)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("安全性")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    // MARK: - YOLO

    /// The desktop's global YOLO — the Shift+click zap on the status bar
    /// (apps/desktop/src/lib/yolo-session.ts:41-56). The gateway keeps it as
    /// the persistent `approvals.mode` in config.yaml, flipped between "off"
    /// (bypass on) and "manual" (bypass off)
    /// (gateway/session_tui_config.py:369-383), so it reaches every session,
    /// the CLI, the TUI and cron, and it survives a restart.
    private var yoloSection: some View {
        Section {
            if config.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("讀取設定中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            } else if isYoloUnsupported {
                EmptyStateView(
                    systemImage: "bolt.slash",
                    title: "這個閘道沒有核准設定",
                    message: "閘道器的設定記錄裡沒有 approvals.mode，所以這裡開不了 YOLO。"
                )
                .listRowSeparator(.hidden)
            } else {
                yoloRow
            }
        } header: {
            SettingsSectionLabel(title: "YOLO")
        } footer: {
            Text("YOLO 是桌面版狀態列上的閃電按鈕（Shift+點擊為全域）：開啟後危險指令會自動核准、不再跳出提示，關閉後批准模式回到「手動」。這個值寫在閘道器的共用設定裡，重啟後仍然有效，也會影響命令列、TUI 與排程工作。每一場對話各自的 YOLO 由聊天畫面負責，那一顆按鈕還沒搬到手機端。")
        }
    }

    private var yoloRow: some View {
        Toggle(isOn: Binding(
            get: { isYoloOn },
            set: { newValue in Task { await setYolo(newValue) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("YOLO：自動核准")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text("自動核准危險指令，不再顯示核准提示。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    /// The gateway's record has to carry the key before the switch means
    /// anything; a gateway without it cannot be asked to bypass approvals.
    private var isYoloUnsupported: Bool {
        config.value(at: "approvals.mode") == nil
            && config.schema?.field("approvals.mode") == nil
    }

    /// YOLO is on when the persistent approval mode is "off" — the same
    /// reading the desktop takes of the gateway's answer
    /// (apps/desktop/src/lib/yolo-session.ts:47).
    private var isYoloOn: Bool {
        config.string(at: "approvals.mode") == "off"
    }

    private func setYolo(_ enabled: Bool) async {
        yoloNotice = nil
        // The desktop writes "off" to turn the bypass on and "manual" to turn
        // it off — a binary switch, not a restore of the mode that was there
        // before (gateway/session_tui_config.py:369-383; the gateway's own
        // comment says "binary: no 'smart' restore"). The REST write lands on
        // the same config.yaml key and the gateway re-emits session info
        // afterwards (hermes_cli/web_routers/config_env.py:196-203).
        guard await config.set("approvals.mode", to: .string(enabled ? "off" : "manual")) else { return }
        yoloNotice = enabled ? "YOLO 已開啟 — 自動核准危險指令。" : "YOLO 已關閉。"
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
