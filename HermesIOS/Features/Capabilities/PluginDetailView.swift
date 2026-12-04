import SwiftUI

/// One installed plugin in full.
///
/// The desktop's plugin detail is a panel with the plugin's settings and the
/// servers it brought; a phone prints the same facts as sections and keeps
/// the write actions in the toolbar.
struct PluginDetailView: View {

    var pluginName: String
    var store: PluginStore

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var showRemoveConfirm = false

    private var plugin: PluginRow? {
        store.plugin(named: pluginName)
    }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            if let plugin {
                content(plugin)
            } else {
                VStack(spacing: Metrics.space3) {
                    ProgressView()
                    Text("正在讀取這個外掛…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(plugin?.displayName ?? pluginName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task { await store.load(settings) }
        .confirmationDialog(
            "移除這個外掛？",
            isPresented: $showRemoveConfirm,
            titleVisibility: .visible
        ) {
            Button("移除", role: .destructive) {
                guard let plugin else { return }
                Task {
                    await store.remove(plugin)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("外掛的檔案會從這台機器上刪除，之後可以從技能市集重新安裝。")
        }
    }

    // MARK: - Content

    private func content(_ plugin: PluginRow) -> some View {
        List {
            Section {
                if !plugin.details.isEmpty {
                    Text(plugin.details)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                }
                LabeledContent("版本", value: plugin.version.isEmpty ? "—" : plugin.version)
                LabeledContent("來源", value: plugin.tierLabel)
                if !plugin.status.isEmpty {
                    LabeledContent("狀態", value: plugin.stateLabel)
                }
                if let catalogName = plugin.catalogName {
                    LabeledContent("目錄名稱", value: catalogName)
                }
                if !plugin.installDir.isEmpty {
                    KeyValueRow(key: "安裝位置", value: plugin.installDir, mono: true)
                }
                if let sha = plugin.installedSha, !sha.isEmpty {
                    KeyValueRow(key: "版本雜湊", value: String(sha.prefix(12)), mono: true)
                }
            } header: {
                Text("外掛")
            }

            Section {
                Toggle(isOn: Binding(
                    get: { plugin.status != "disabled" },
                    set: { next in Task { await store.setEnabled(plugin, enabled: next) } }
                )) {
                    Label("啟用這個外掛", systemImage: "power")
                }
                .disabled(store.busyKeys.contains(plugin.id))
            } header: {
                Text("啟用狀態")
            }

            if !plugin.tools.isEmpty {
                Section {
                    ForEach(plugin.tools, id: \.self) { tool in
                        Text(tool)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textSecondary)
                    }
                } header: {
                    Text("帶進的工具")
                }
            }

            if !plugin.servers.isEmpty {
                Section {
                    ForEach(plugin.servers) { server in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(server.name)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer()
                                Text(server.stateLabel)
                                    .font(Typo.meta)
                                    .foregroundStyle(server.state == "connected" ? Palette.badgeGreen : Palette.badgeAmber)
                            }
                            if !server.sentence.isEmpty {
                                Text(server.sentence)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("MCP 伺服器")
                }
            }

            if !plugin.settingsSchema.isEmpty {
                Section {
                    ForEach(plugin.settingsSchema) { field in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(field.label)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                if field.required {
                                    TagPill(text: "必填", tint: Palette.badgeAmber)
                                }
                                Spacer()
                                Text(field.displayValue)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            if !field.details.isEmpty {
                                Text(field.details)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            if let env = field.env, !env.isEmpty {
                                Text(env)
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("設定")
                } footer: {
                    Text("外掛的設定由 gateway 保管，iPhone 只讀取現況。")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let plugin, plugin.updateAvailable {
                    Button {
                        Task { await store.update(plugin) }
                    } label: {
                        Label("更新", systemImage: "arrow.down.circle")
                    }
                }
                Button {
                    Task { await store.check() }
                } label: {
                    Label("檢查更新", systemImage: "arrow.triangle.2.circlepath")
                }
                Button(role: .destructive) {
                    showRemoveConfirm = true
                } label: {
                    Label("移除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }
    }
}
