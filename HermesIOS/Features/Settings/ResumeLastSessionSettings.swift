import SwiftUI

/// The "continue the last conversation" switch — the desktop's
/// `display.resume_last_session`.
///
/// The desktop keeps the switch in its appearance settings
/// (apps/desktop/src/app/settings/appearance-settings.tsx) and the value in
/// the gateway's shared config record, so the phone writes it to the same
/// record (GET /api/config + PUT /api/config) instead of a device-local
/// preference: the desktop and the phone then agree on the same gateway.
///
/// The desktop's switch lives in the appearance page; the phone keeps it on
/// its own page because the appearance page here is about colour, theme and
/// text size, none of which this switch touches.
struct ResumeLastSessionSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    /// The config key the desktop writes.
    private static let path = "display.resume_last_session"

    var body: some View {
        List {
            Section {
                if isUnsupported {
                    EmptyStateView(
                        systemImage: "questionmark.circle",
                        title: "這個閘道沒有對話設定",
                        message: "閘道器的設定記錄裡沒有 display.resume_last_session，所以這裡開不了這個選項。"
                    )
                    .listRowSeparator(.hidden)
                } else {
                    toggleRow
                }
            } header: {
                SettingsSectionLabel(title: "對話")
            } footer: {
                Text("開啟之後，下次啟動 App 會回到上次開著的那場對話；關閉之後就不會。這個值存在閘道器的共用設定裡，桌面版與手機版讀到的是同一個。")
            }

            if config.isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("讀取設定中…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            if let error = config.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "這個設定存不下來", message: error)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("上次對話")
        .task {
            await config.configure(with: settings)
            // The shared config belongs to the profile the phone is on, the
            // same way the desktop writes it into the active profile's scope.
            await config.setProfile(store.activeProfileName)
            await config.load()
        }
        .refreshable {
            await config.load()
        }
    }

    // MARK: - Rows

    private var toggleRow: some View {
        Toggle(isOn: Binding(
            get: { config.bool(at: Self.path) ?? true },
            set: { newValue in Task { await config.set(Self.path, to: .bool(newValue)) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("繼續上次對話")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text("啟動時回到上次開著的那場對話。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .disabled(config.isLoading)
    }

    /// The gateway's record without the key: the setting is not there, so
    /// there is nothing to switch.
    private var isUnsupported: Bool {
        guard !config.isLoading, config.errorMessage == nil else { return false }
        guard !config.record.isEmpty else { return false }
        return config.value(at: Self.path) == nil
    }
}
