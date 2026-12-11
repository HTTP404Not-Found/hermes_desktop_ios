import SwiftUI

/// The memory screen — the desktop's "Memory & Context" page.
///
/// The provider inventory, the built-in file counts and the per-layer status
/// come from the gateway; the context and compression knobs are config
/// fields.
struct MemorySettingsView: View {
    @Environment(AppSettings.self) private var settings

    @State private var memory = MemorySettingsStore()
    @State private var config = SettingsStore()
    @State private var selectedProvider: String?
    @State private var pendingReset: String?

    /// The context engines the desktop offers — its schema-side override for a
    /// gateway whose own schema declares only "default" and "custom"
    /// (apps/desktop/src/app/settings/constants.ts:238). "compressor" is the
    /// built-in lossy summarizer and the shipped default
    /// (hermes_cli/config_defaults.py:1248), so the phone lists it too; the
    /// desktop's picker prefers that list over the schema's own options
    /// (apps/desktop/src/app/settings/config-field.tsx:146).
    private static let contextEngines = ["compressor", "default", "custom"]

    var body: some View {
        List {
            providerSection
            filesSection
            externalSection
            contextSection
            compressionSection
            curatorSection
            if let errorMessage = memory.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let notice = memory.notice {
                Section {
                    InlineBanner(kind: .success, title: notice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("記憶")
        .task {
            await memory.configure(with: settings)
            await config.configure(with: settings)
            await load()
        }
        .refreshable { await load() }
        .confirmationDialog(
            "確定要刪除記憶檔？",
            isPresented: Binding(
                get: { pendingReset != nil },
                set: { if !$0 { pendingReset = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingReset {
                Button("刪除", role: .destructive) {
                    Task {
                        await memory.reset(target: target)
                        pendingReset = nil
                    }
                }
                Button("取消", role: .cancel) { pendingReset = nil }
            }
        } message: {
            Text("這個動作無法復原。")
        }
    }

    // MARK: - Loading

    private func load() async {
        await memory.load()
        await config.load()
    }

    // MARK: - Provider

    private var providerSection: some View {
        Section {
            if let status = memory.status {
                SettingsDetailRow(
                    key: "目前提供者",
                    value: status.active?.isEmpty == false ? (status.active ?? "內建") : "內建"
                )
                if !status.isExternalActive {
                    Text("外接的記憶提供者需要自己的憑證；選了之後才能在下面設定。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }

            if let providers = memory.status?.providers, !providers.isEmpty {
                ForEach(providers) { provider in
                    providerRow(provider)
                }
            } else if memory.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text("這個後端只提供內建記憶。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "記憶提供者")
        }
    }

    private func providerRow(_ provider: SettingsMemoryStatus.Provider) -> some View {
        Button {
            selectedProvider = provider.name
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    if let description = provider.description, !description.isEmpty {
                        Text(description)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if memory.status?.active == provider.name {
                    StatusChip(text: "使用中", kind: .running)
                } else if provider.available == false {
                    StatusChip(text: "不可用", kind: .empty)
                } else if provider.configured == true {
                    StatusChip(text: "已設定", kind: .defaultChip)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .buttonStyle(.plain)
        .sheet(item: Binding(
            get: { selectedProvider.map { ProviderSheetTarget(name: $0) } },
            set: { selectedProvider = $0?.name }
        )) { target in
            MemoryProviderSheet(provider: target.name, memory: memory)
        }
    }

    /// The sheet's own identity.
    private struct ProviderSheetTarget: Identifiable {
        let name: String
        var id: String { name }
    }

    // MARK: - Built-in files

    private var filesSection: some View {
        Section {
            SettingsDetailRow(
                key: "記憶檔",
                value: "\(memory.status?.memoryFileCount ?? 0) 個"
            )
            SettingsDetailRow(
                key: "使用者檔",
                value: "\(memory.status?.userFileCount ?? 0) 個"
            )
            Button(role: .destructive) {
                pendingReset = "all"
            } label: {
                Text("清除全部記憶檔")
            }
        } header: {
            SettingsSectionLabel(title: "內建記憶檔")
        } footer: {
            Text("內建記憶放在後端的 Hermes 目錄裡；刪除後代理會重新累積。")
        }
    }

    // MARK: - External provider

    private var externalSection: some View {
        Section {
            if let status = memory.status, status.isExternalActive, let name = status.active {
                Button {
                    selectedProvider = name
                } label: {
                    HStack {
                        Text("設定 \(name) 的憑證")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            } else {
                Text("目前使用內建記憶，沒有需要設定的外部憑證。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "外部提供者")
        }
    }

    // MARK: - Curator

    private var curatorSection: some View {
        Section {
            if let curator = memory.curator {
                SettingsDetailRow(
                    key: "執行間隔",
                    value: curator.intervalHours.map { "\($0) 小時" } ?? "未知"
                )
                if let last = curator.lastRunAt {
                    SettingsDetailRow(key: "上次執行", value: last.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("暫停策展", isOn: Binding(
                    get: { curator.paused == true },
                    set: { newValue in Task { await memory.setCuratorPaused(newValue) } }
                ))
            } else {
                Text("這個後端沒有回報策展狀態。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "記憶策展")
        } footer: {
            Text("策展會在閒置時整理記憶，把過期的內容歸檔。")
        }
    }

    // MARK: - Context & compression

    private var contextSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "memory.memory_enabled",
                title: "啟用記憶"
            )
            SettingsConfigField(
                store: config,
                path: "memory.user_profile_enabled",
                title: "啟用使用者側寫"
            )
            SettingsConfigField(
                store: config,
                path: "memory.memory_char_limit",
                title: "記憶字元上限",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "memory.user_char_limit",
                title: "使用者側寫字元上限",
                placeholder: "0"
            )
        } header: {
            SettingsSectionLabel(title: "持久記憶")
        }
    }

    private var compressionSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "context.engine",
                title: "情境引擎",
                subtitle: "壓縮器、預設或自訂引擎",
                emptyOption: "（沿用後端預設）",
                options: Self.contextEngines
            )
            SettingsConfigField(
                store: config,
                path: "compression.enabled",
                title: "啟用壓縮"
            )
            SettingsConfigField(
                store: config,
                path: "compression.threshold",
                title: "壓縮門檻",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "compression.target_ratio",
                title: "壓縮目標比例",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "compression.protect_last_n",
                title: "保留最近訊息",
                placeholder: "0"
            )
        } header: {
            SettingsSectionLabel(title: "情境與壓縮")
        }
    }
}
