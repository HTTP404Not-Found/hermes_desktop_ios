import SwiftUI

/// The browser screen — the desktop's "Browser" page.
///
/// Three keys (app/settings/constants.ts): the real browser profile, the
/// private-URL switch and the local-browser switch, split into a profile and
/// a network subpage (config-subpages.ts).
struct BrowserSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    var body: some View {
        List {
            profileSection
            networkSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("瀏覽器")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    private var profileSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "browser.use_real_profile",
                title: "使用我的真實瀏覽器設定檔"
            )
        } header: {
            SettingsSectionLabel(title: "瀏覽器設定檔")
        } footer: {
            Text("本機瀏覽會使用你的真實登入狀態。Hermes 會將預設瀏覽器的設定（Cookie、登入資訊與偏好）複製成受管理的快照，再以內建的 Chromium 驅動它——不會直接開啟你正在使用的設定檔，且每次執行都會從目前的設定檔重新整理副本。設定雲端瀏覽器後端時，也允許代理視需要開啟本機真實設定檔工作階段。僅支援 Chromium 系瀏覽器（Chrome、Edge、Brave、Brave Origin、Chromium）；若預設瀏覽器並非 Chromium 系，會顯示明確錯誤。預設關閉。")
        }
    }

    private var networkSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "browser.allow_private_urls",
                title: "瀏覽器私有 URL"
            )
            SettingsConfigField(
                store: config,
                path: "browser.auto_local_for_private_urls",
                title: "私有 URL 使用本機瀏覽器"
            )
        } header: {
            SettingsSectionLabel(title: "本機與私人網址")
        }
    }
}
