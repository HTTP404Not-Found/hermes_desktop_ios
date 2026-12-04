import SwiftUI
import UIKit

/// The advanced screen — the desktop's "Advanced" page.
///
/// The agent's limits, the toolsets it may use, where its shell runs, how much
/// tool output is kept, and the config transfer the desktop keeps in its nav
/// footer.
struct AdvancedSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()
    @State private var advanced = AdvancedSettingsStore()
    @State private var notice: String?
    @State private var errorMessage: String?
    @State private var pendingReset = false
    @State private var isImporting = false
    @State private var shareTarget: ShareTarget?

    var body: some View {
        List {
            limitsSection
            toolsSection
            terminalSection
            outputSection
            transferSection
            updateSection
            if let notice {
                Section {
                    InlineBanner(kind: .success, title: notice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("進階")
        .task {
            await config.configure(with: settings)
            await advanced.configure(with: settings)
            await load()
        }
        .refreshable { await load() }
        .confirmationDialog(
            "確定要重設設定？",
            isPresented: $pendingReset,
            titleVisibility: .visible
        ) {
            Button("重設為預設值", role: .destructive) {
                Task { await resetConfig() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("後端的設定會回到 Hermes 的預設值，無法復原。")
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                Task { await importConfig(from: url) }
            case .failure:
                break
            }
        }
        .sheet(item: $shareTarget) { target in
            SettingsShareSheet(items: [target.url])
        }
    }

    private struct ShareTarget: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private func load() async {
        await config.load()
        await advanced.load()
        await store.loadModelInfo()
    }

    // MARK: - Limits

    private var limitsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "agent.max_turns",
                title: "最大回合數",
                subtitle: "0 或留空代表不限制",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "agent.api_max_retries",
                title: "API 重試次數",
                placeholder: "3"
            )
            SettingsConfigField(
                store: config,
                path: "agent.service_tier",
                title: "快速模式",
                emptyOption: "（關閉）"
            )
        } header: {
            SettingsSectionLabel(title: "代理限制")
        } footer: {
            Text("回合上限直接影響手機的耗電與流量。")
        }
    }

    // MARK: - Tools

    private var toolsSection: some View {
        Section {
            if store.toolsets.isEmpty {
                Text("這個後端沒有回報工具集。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(store.toolsets) { toolset in
                    Toggle(toolset.displayLabel, isOn: Binding(
                        get: { enabledToolsets.contains(toolset.name) },
                        set: { newValue in Task { await setToolset(toolset, enabled: newValue) } }
                    ))
                }
            }
            SettingsConfigField(
                store: config,
                path: "agent.tool_use_enforcement",
                title: "工具呼叫要求",
                subtitle: "代理是否必須呼叫工具才能回答",
                emptyOption: "（自動）"
            )
        } header: {
            SettingsSectionLabel(title: "工具存取")
        }
    }

    private var enabledToolsets: Set<String> {
        let items = config.list(at: "toolsets") ?? []
        return Set(items.compactMap(\.string))
    }

    private func setToolset(_ toolset: ToolsetInfo, enabled: Bool) async {
        var names = enabledToolsets
        if enabled {
            names.insert(toolset.name)
        } else {
            names.remove(toolset.name)
        }
        await config.set(
            "toolsets",
            to: .array(names.sorted().map { HermesValue.string($0) })
        )
    }

    // MARK: - Terminal

    private var terminalSection: some View {
        Section {
            if let backends = advanced.backends?.backends, !backends.isEmpty {
                ForEach(backends) { backend in
                    Button {
                        Task { await advanced.selectTerminalBackend(backend.name) }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(backend.displayLabel)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                if let description = backend.description, !description.isEmpty {
                                    Text(description)
                                        .font(Typo.meta)
                                        .foregroundStyle(Palette.textTertiary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 8)
                            if backend.active == true {
                                StatusChip(text: "使用中", kind: .running)
                            } else if backend.status == "ready" {
                                StatusChip(text: "可用", kind: .defaultChip)
                            } else if backend.status == "needs_setup" {
                                StatusChip(text: "需要設定", kind: .warning)
                            } else {
                                StatusChip(text: "不可用", kind: .empty)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("這個後端沒有回報終端後端；代理的 shell 跑在後端那台機器上。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            SettingsConfigField(
                store: config,
                path: "terminal.timeout",
                title: "終端逾時",
                subtitle: "秒",
                placeholder: "30"
            )
        } header: {
            SettingsSectionLabel(title: "終端後端")
        }
    }

    // MARK: - Output

    private var outputSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "tool_output.max_bytes",
                title: "工具輸出上限",
                subtitle: "位元組",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "tool_output.max_lines",
                title: "工具輸出行數上限",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "tool_output.max_line_length",
                title: "單行長度上限",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "checkpoints.max_snapshots",
                title: "快照數量上限",
                placeholder: "0"
            )
        } header: {
            SettingsSectionLabel(title: "輸出限制")
        } footer: {
            Text("手機螢幕小，較小的輸出上限也會省下傳輸量。")
        }
    }

    // MARK: - Config transfer

    private var transferSection: some View {
        Section {
            Button {
                Task { await exportConfig() }
            } label: {
                Label("匯出設定檔", systemImage: "square.and.arrow.up")
                    .font(Typo.body)
            }
            Button {
                isImporting = true
            } label: {
                Label("匯入設定檔", systemImage: "square.and.arrow.down")
                    .font(Typo.body)
            }
            Button(role: .destructive) {
                pendingReset = true
            } label: {
                Label("重設為預設值", systemImage: "arrow.counterclockwise")
                    .font(Typo.body)
            }
        } header: {
            SettingsSectionLabel(title: "設定檔轉移")
        } footer: {
            Text("匯出的是後端目前的設定；匯入會覆蓋它。")
        }
    }

    private func exportConfig() async {
        guard let data = config.exportData() else {
            errorMessage = "無法讀取目前的設定。"
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hermes-config.json")
        do {
            try data.write(to: url, options: .atomic)
            shareTarget = ShareTarget(url: url)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func importConfig(from url: URL) async {
        let needsScope = url.startAccessingSecurityScopedResource()
        defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            errorMessage = "無法讀取這個檔案。"
            return
        }
        if await config.importData(data) {
            notice = "已匯入設定。"
            await config.load()
        } else {
            errorMessage = config.errorMessage
        }
    }

    private func resetConfig() async {
        guard let defaults = await config.defaults() else {
            errorMessage = config.errorMessage
            return
        }
        if await config.replaceRecord(with: defaults) {
            notice = "已重設為預設值。"
            await config.load()
        } else {
            errorMessage = config.errorMessage
        }
    }

    // MARK: - Update

    private var updateSection: some View {
        Section {
            if let update = advanced.update {
                SettingsDetailRow(key: "目前版本", value: update.currentVersion ?? "未知")
                if let method = update.installMethod {
                    SettingsDetailRow(key: "安裝方式", value: method)
                }
                if let behind = update.behind {
                    SettingsDetailRow(key: "落後", value: behind == 0 ? "已是最新" : "\(behind) 個提交")
                }
                if let message = update.message, !message.isEmpty {
                    Text(message)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
                if update.canApply == true {
                    Button {
                        Task { await advanced.applyUpdate() }
                    } label: {
                        HStack {
                            Text("套用更新")
                            Spacer()
                            if advanced.isWorking {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(advanced.isWorking)
                }
            } else {
                Text("尚未檢查。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Button {
                Task { await checkUpdate() }
            } label: {
                HStack {
                    Text("檢查更新")
                    Spacer()
                    if advanced.isLoading {
                        ProgressView().controlSize(.small)
                    }
                }
            }
        } header: {
            SettingsSectionLabel(title: "後端更新")
        } footer: {
            Text("更新由後端自己執行；手機只是下達指令。")
        }
    }

    private func checkUpdate() async {
        await advanced.checkForUpdate()
    }
}

// MARK: - Share sheet

/// The iOS share sheet for a file the settings screens produced.
struct SettingsShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
