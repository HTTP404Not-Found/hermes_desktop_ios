import SwiftUI

/// The phone's notification and sound settings.
///
/// The desktop splits this into two subpages — 桌面通知 and 聲音
/// (apps/desktop/src/app/settings/notifications-settings.tsx) — and the phone
/// keeps them as two sections of one screen, the way the desktop's redesign
/// shell groups them.
struct NotificationSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var coordinator = NotificationCoordinator.shared

    var body: some View {
        List {
            statusSection
            alertsSection
            soundsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("通知")
        .task { await coordinator.prepare() }
    }

    // MARK: - Status

    @ViewBuilder
    private var statusSection: some View {
        if coordinator.isReadingPermission || coordinator.isRequestingPermission {
            Section {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("讀取通知權限…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        if coordinator.permission == .denied {
            Section {
                InlineBanner(
                    kind: .warning,
                    title: "系統沒有允許通知",
                    message: "桌面通知不會出現。請到「設定 → 通知 → Hermes」允許通知。"
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        if let notice = coordinator.notice {
            Section {
                InlineBanner(
                    kind: bannerKind(notice.kind),
                    title: bannerTitle(notice.kind),
                    message: notice.message
                )
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
    }

    // MARK: - Alerts

    private var alertsSection: some View {
        Section {
            Toggle("啟用通知", isOn: Binding(
                get: { settings.nativeNotificationsEnabled },
                set: { settings.nativeNotificationsEnabled = $0 }
            ))

            ForEach(NotificationKind.allCases) { kind in
                Toggle(isOn: Binding(
                    get: { settings.nativeNotificationKinds[kind.rawValue] ?? true },
                    set: { setKind(kind, $0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.label)
                        Text(kind.detail)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .disabled(!settings.nativeNotificationsEnabled)
            }

            if settings.nativeNotificationsEnabled && enabledKinds.isEmpty {
                EmptyStateView(
                    systemImage: "bell.badge",
                    title: "沒有任何種類會提醒你",
                    message: "把上面其中一種打開，Hermes 才會在那些時候送出通知。"
                )
                .listRowSeparator(.hidden)
            }

            Button {
                Task { await coordinator.sendTestNotification() }
            } label: {
                Label("傳送測試通知", systemImage: "bell.badge")
            }
        } header: {
            SettingsSectionLabel(title: "桌面通知")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("關閉後靜音下方所有通知。")
                Text("目前手機端只有「需要核准」「需要輸入」「回覆就緒」「本輪失敗」四種會被派送；其餘四種保留桌面版的開關，等對應的事件來源接上後就會生效。")
                Text("iOS 進入背景會暫停 App，閘道器的事件就收不到了，所以這裡的通知是在 App 還在前景（事件送得進來）時派發的。")
            }
        }
    }

    // MARK: - Sounds

    private var soundsSection: some View {
        Section {
            Toggle("靜音介面提示音", isOn: Binding(
                get: { settings.hapticsMuted },
                set: { settings.hapticsMuted = $0 }
            ))

            Picker("完成提示音", selection: Binding(
                get: { selectedSound },
                set: { newValue in
                    settings.completionSoundVariantID = newValue
                    coordinator.playCompletionSound(bypassingMute: true)
                }
            )) {
                ForEach(CompletionSound.allCases) { option in
                    Text(option.label).tag(option.id)
                }
            }

            Button {
                coordinator.playCompletionSound(bypassingMute: true)
            } label: {
                Label("預覽", systemImage: "play.circle")
            }
        } header: {
            SettingsSectionLabel(title: "聲音")
        } footer: {
            Text("代理回合結束時播放。iOS 沒有桌面版那十四個合成音色，這裡改用系統本身的提示音；「靜音介面提示音」也會一併關掉通知的聲音與觸感，預覽則仍然會播放。")
        }
    }

    // MARK: - Helpers

    private var enabledKinds: [NotificationKind] {
        NotificationKind.allCases.filter { settings.nativeNotificationKinds[$0.rawValue] ?? true }
    }

    /// A stored id that no longer names a sound falls back to the default,
    /// the way the desktop resolves an out-of-range variant id.
    private var selectedSound: Int {
        CompletionSound(rawValue: settings.completionSoundVariantID)?.id ?? CompletionSound.fanfare.id
    }

    private func setKind(_ kind: NotificationKind, _ enabled: Bool) {
        var kinds = settings.nativeNotificationKinds
        kinds[kind.rawValue] = enabled
        settings.nativeNotificationKinds = kinds
    }

    private func bannerKind(_ kind: NotificationCoordinator.Notice.Kind) -> InlineBanner.Kind {
        switch kind {
        case .info: return .info
        case .success: return .success
        case .error: return .error
        }
    }

    private func bannerTitle(_ kind: NotificationCoordinator.Notice.Kind) -> String {
        switch kind {
        case .info: return "通知"
        case .success: return "已完成"
        case .error: return "發生錯誤"
        }
    }
}
