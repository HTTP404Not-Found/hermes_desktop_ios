import SwiftUI

/// The plugins screen — the desktop's "Plugins" settings page.
///
/// A plugin's settings page is a form the plugin itself contributes, and
/// plugins on the desktop are JavaScript bundles. The gateway hosts the plugin
/// folders, so the phone can show which ones are installed; their settings
/// pages stay on the desktop.
struct PluginsSettingsView: View {
    @Environment(AppSettings.self) private var settings

    @State private var plugins = PluginsSettingsStore()

    var body: some View {
        List {
            noticeSection
            installedSection
            if let errorMessage = plugins.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "無法讀取外掛清單", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if plugins.root == nil && !plugins.isLoading && plugins.errorMessage == nil {
                EmptyStateView(
                    systemImage: "puzzlepiece.extension.fill",
                    title: "這個後端不提供外掛",
                    message: "外掛清單由後端的網頁介面提供，這個閘道沒有開啟它。"
                )
            }
        }
        .navigationTitle("外掛")
        .task {
            await plugins.configure(with: settings)
            await plugins.load()
        }
        .refreshable { await plugins.load() }
    }

    private var noticeSection: some View {
        Section {
            InlineBanner(
                kind: .info,
                title: "外掛的設定頁在桌面版上",
                message: "每個外掛會帶著自己的設定表單，那些表單由桌面版的 JavaScript 外掛提供，iPhone 沒有辦法執行。"
            )
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private var installedSection: some View {
        Section {
            if let root = plugins.root, !root.isEmpty {
                SettingsDetailRow(key: "外掛資料夾", value: root, mono: true)
            }

            if plugins.isLoading {
                ProgressView().controlSize(.small)
            } else if plugins.plugins.isEmpty {
                Text("這個後端沒有安裝任何桌面外掛。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(plugins.plugins) { plugin in
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Primitive.violet)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(plugin.name)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            if let path = plugin.path {
                                Text(path)
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        } header: {
            SettingsSectionLabel(title: "已安裝的外掛")
        } footer: {
            Text("外掛本身仍可在桌面版的「能力 › 外掛」裡安裝與管理。")
        }
    }
}
