import SwiftUI

/// The workspace screen — the desktop's "Workspace" page.
///
/// The desktop's workspace section holds the project's default folder, the
/// repository scan and the shell and execution settings (app/settings/
/// constants.ts), split into a projects, a shell and a files subpage
/// (config-subpages.ts).
struct WorkspaceSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    var body: some View {
        List {
            projectsSection
            shellSection
            filesSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("工作區")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    // MARK: - Sections

    private var projectsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "terminal.cwd",
                title: "工作目錄",
                subtitle: "工具與終端機操作的預設專案資料夾。"
            )
            SettingsConfigField(
                store: config,
                path: "desktop.repo_scan_enabled",
                title: "自動探索程式碼儲存庫",
                subtitle: "掃描本機資料夾，並在「專案」中顯示 Git 程式碼儲存庫。"
            )
            SettingsConfigListField(
                store: config,
                path: "desktop.repo_scan_roots",
                title: "程式碼儲存庫掃描根目錄",
                subtitle: "要掃描的資料夾。留空時掃描主目錄。",
                placeholder: "新增要掃描的資料夾"
            )
            SettingsConfigListField(
                store: config,
                path: "desktop.repo_scan_exclude_paths",
                title: "排除的程式碼儲存庫路徑",
                subtitle: "探索程式碼儲存庫時略過這些資料夾及其子目錄。",
                placeholder: "新增要排除的路徑"
            )
        } header: {
            SettingsSectionLabel(title: "專案與探索")
        }
    }

    private var shellSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "terminal.persistent_shell",
                title: "持久化 Shell",
                subtitle: "後端支援時，在指令之間保留 Shell 狀態。"
            )
            SettingsConfigField(
                store: config,
                path: "terminal.env_passthrough",
                title: "環境變數傳遞",
                subtitle: "傳入工具執行的環境變數。"
            )
        } header: {
            SettingsSectionLabel(title: "Shell 環境")
        }
    }

    private var filesSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "code_execution.mode",
                title: "程式碼執行模式",
                subtitle: "程式碼執行被限制在目前專案中的嚴格程度。",
                options: codeExecutionOptions
            )
            SettingsConfigField(
                store: config,
                path: "file_read_max_chars",
                title: "檔案讀取上限",
                subtitle: "Hermes 單次檔案讀取可讀取的最大字元數。"
            )
        } header: {
            SettingsSectionLabel(title: "檔案與執行")
        }
    }

    /// The desktop's schema-side override applies when the gateway's schema
    /// only says "string" (constants.ts ENUM_OPTIONS); a schema that
    /// declares a select keeps its own options.
    private var codeExecutionOptions: [String]? {
        if config.schema?.field("code_execution.mode")?.type == "select" { return nil }
        return ["project", "strict"]
    }
}
