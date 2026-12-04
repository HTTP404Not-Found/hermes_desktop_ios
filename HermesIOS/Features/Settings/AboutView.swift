import SwiftUI

/// The about screen — the desktop's "About" page.
///
/// The phone's own version, the backend's version, how the backend was
/// installed and what code it runs. An iOS app cannot update itself outside
/// the App Store, so the update row points at the App Store instead.
struct AboutView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var advanced = AdvancedSettingsStore()

    var body: some View {
        List {
            appSection
            backendSection
            updateSection
            linksSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("關於")
        .task {
            await advanced.configure(with: settings)
            await advanced.checkForUpdate()
        }
        .refreshable { await advanced.checkForUpdate() }
    }

    // MARK: - App

    private var appSection: some View {
        Section {
            HStack(spacing: 14) {
                BrandMark(size: 24)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)

            SettingsDetailRow(key: "App 版本", value: appVersion)
            SettingsDetailRow(key: "組建版本", value: buildNumber)
        } header: {
            SettingsSectionLabel(title: "Hermes iOS")
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
    }

    private var buildNumber: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
    }

    // MARK: - Backend

    private var backendSection: some View {
        Section {
            if let status = store.serverStatus {
                SettingsDetailRow(key: "閘道版本", value: status.version ?? "未知")
                if let release = status.releaseDate, !release.isEmpty {
                    SettingsDetailRow(key: "釋出日期", value: release)
                }
                if let home = status.hermesHome {
                    SettingsDetailRow(key: "Hermes 目錄", value: home, mono: true)
                }
            } else {
                Text("尚未連線到閘道。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            if let update = advanced.update {
                SettingsDetailRow(key: "安裝方式", value: installMethodLabel(update.installMethod))
                if let source = update.sourceVersion, !source.isEmpty {
                    SettingsDetailRow(key: "來源版本", value: source)
                }
                if let channel = update.channel, !channel.isEmpty {
                    SettingsDetailRow(key: "更新頻道", value: channel)
                }
                if let branch = update.branch, !branch.isEmpty {
                    SettingsDetailRow(key: "分支", value: branch)
                }
                if let sha = latestSHA(update) {
                    SettingsDetailRow(key: "程式碼 SHA", value: sha, mono: true)
                }
            }
        } header: {
            SettingsSectionLabel(title: "後端")
        }
    }

    /// The newest commit the backend is behind — a source install reports its
    /// code SHA only there.
    private func latestSHA(_ update: HermesUpdateCheck) -> String? {
        update.commits?.first?.sha
    }

    // MARK: - Update

    private var updateSection: some View {
        Section {
            if let update = advanced.update {
                if update.updateAvailable == true {
                    SettingsDetailRow(key: "後端更新", value: "有可用更新")
                } else if let message = update.message, !message.isEmpty {
                    Text(message)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
                if let command = update.updateCommand, !command.isEmpty {
                    SettingsDetailRow(key: "更新指令", value: command, mono: true)
                }
            }

            Button {
                Task { await advanced.checkForUpdate() }
            } label: {
                HStack {
                    Text("檢查後端更新")
                    Spacer()
                    if advanced.isLoading {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(advanced.isLoading)
        } header: {
            SettingsSectionLabel(title: "更新")
        } footer: {
            Text("iPhone 上的 Hermes 透過 App Store 更新；後端的更新由後端自己執行。")
        }
    }

    // MARK: - Links

    private var linksSection: some View {
        Section {
            if let url = URL(string: "https://github.com/NousResearch/hermes-agent") {
                Link(destination: url) {
                    Label("Hermes 原始碼", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(Typo.body)
                }
            }
            if let url = URL(string: "https://portal.nousresearch.com") {
                Link(destination: url) {
                    Label("Nous Portal", systemImage: "globe")
                        .font(Typo.body)
                }
            }
            if let url = URL(string: "https://nousresearch.com") {
                Link(destination: url) {
                    Label("Nous Research", systemImage: "building.2")
                        .font(Typo.body)
                }
            }
        } header: {
            SettingsSectionLabel(title: "連結")
        }
    }

    private func installMethodLabel(_ method: String?) -> String {
        switch method {
        case .some("git"): return "Git 原始碼"
        case .some("docker"): return "Docker"
        case .some("nix"), .some("nixos"): return "Nix"
        case .some("apt"): return "APT"
        case .some("desktop-app"): return "桌面應用程式"
        case .some("managed-runtime"): return "外部管理的執行環境"
        case .some(let other): return other
        case .none: return "未知"
        }
    }
}
