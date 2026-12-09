import Foundation
import Observation

// MARK: - Connection

/// The connection screen's own state: what the gateway's web access is doing
/// and whether the backend is behind an update.
@MainActor
@Observable
final class ConnectionSettingsStore {
    private(set) var webAccess: WebAccessChange?
    private(set) var update: HermesUpdateCheck?
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var isCheckingUpdate = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            webAccess = try await client.webAccessState()
        } catch {
            // `/api/webapp-access/*` only exists where the gateway serves a
            // browser app (`SurfacePolicy.web_access`). A plain `serve` or
            // `dashboard` answers 404, and that is not a failure the user can
            // act on — the pane is simply not part of this deployment.
            if !HermesError.isMissingFeature(error) {
                errorMessage = HermesStore.describe(error)
            }
        }
    }

    /// What the gateway is doing with the saved Web Access config.
    ///
    /// The desktop's own phases
    /// (apps/desktop/src/app/settings/web-access-settings.tsx, `phaseOf`):
    /// the saved config and what the gateway serves can disagree, and that
    /// difference is what the restart button is for.
    enum WebAccessPhase: String {
        /// The config turns it off, but the gateway still serves it.
        case pendingOff
        case off
        case serving
        /// The config turns it on, but the gateway has not applied it.
        case pendingOn
        case unavailable
    }

    var webAccessPhase: WebAccessPhase { Self.phase(of: webAccess) }

    /// The phase of a Web Access state.
    static func phase(of state: WebAccessChange?) -> WebAccessPhase {
        guard let state else { return .off }
        let enabled = state.enabled == true
        let serving = state.resolvedState == "serving"
        if !enabled { return serving ? .pendingOff : .off }
        if serving, let url = state.resolvedUrl, let port = state.port,
           URL(string: url)?.port == port {
            return .serving
        }
        return state.resolvedState == "unavailable" ? .unavailable : .pendingOn
    }

    /// Do what the one button says: start, restart or stop.
    func applyWebAccessChange() async {
        switch webAccessPhase {
        case .off:
            await startWebAccess()
        case .pendingOff, .pendingOn:
            await restartWebAccess()
        case .serving, .unavailable:
            await stopWebAccess()
        }
    }

    /// Turn the served web app on.
    func startWebAccess() async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            webAccess = try await client.startWebAccess(mode: "lan")
            notice = "已開啟 Web 存取。"
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Turn the served web app off.
    func stopWebAccess() async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            webAccess = try await client.stopWebAccess()
            notice = "已關閉 Web 存取。"
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Restart the gateway onto the saved Web Access config.
    ///
    /// A refused restart is not a failure: the saved config stays and
    /// applies at the next gateway restart, so the pane says "restart
    /// needed" instead of failing (the desktop does the same).
    func restartWebAccess() async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let change = try await client.restartWebAccess()
            webAccess = change
            guard change.restartStarted == true else {
                notice = change.restartBusy == true
                    ? "閘道器正在處理其他變更，設定已保留但尚未套用。"
                    : "設定已保留，但閘道器這次沒有重新啟動，會在下次重新啟動時套用。"
                return
            }
            await waitForRestart(pid: change.restartPid)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Poll the status until the restarted gateway serves the saved config.
    ///
    /// Until the old gateway exits it still answers with what it served
    /// before, so the wait is what tells the two apart (the desktop polls
    /// every 1.5 seconds for up to 90 seconds).
    private func waitForRestart(pid: Int?) async {
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(1500))
            guard let status = try? await client.webAccessState() else { continue }
            webAccess = status
            if let failure = status.restartFailure, failure.pid == pid {
                errorMessage = failure.reason ?? "這次重新啟動閘道失敗了。"
                return
            }
            let phase = Self.phase(of: status)
            if phase != .pendingOn, phase != .pendingOff {
                notice = "閘道器已經套用新的設定。"
                return
            }
        }
        notice = "閘道器還沒有套用新的設定，可以稍後再試一次。"
    }

    /// Turn the served web app on or off.
    func toggleWebAccess() async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let enabled = webAccess?.enabled == true
            let change = enabled
                ? try await client.stopWebAccess()
                : try await client.startWebAccess(mode: "lan")
            webAccess = change
            notice = enabled ? "已關閉 Web 存取。" : "已開啟 Web 存取。"
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Ask the gateway whether it is behind.
    func checkForUpdate() async {
        isCheckingUpdate = true
        errorMessage = nil
        defer { isCheckingUpdate = false }
        do {
            update = try await client.backendUpdateCheck(force: true)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Providers

/// The provider screen's own state: the OAuth catalog, the stored
/// credentials and the custom endpoints.
@MainActor
@Observable
final class ProviderSettingsStore {
    private(set) var oauthProviders: [OAuthProviderInfo] = []
    private(set) var envEntries: [EnvEntry] = []
    private(set) var endpoints: SettingsCustomEndpoints?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var baseURL: URL?
    @ObservationIgnored private var apiKey: String = ""

    func configure(with settings: AppSettings) async {
        baseURL = settings.normalizedServerURL
        apiKey = settings.apiKey
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let providersTask: [OAuthProviderInfo] = client.oauthProviders()
            async let envTask: [String: EnvVarInfo] = client.envVars()
            let (providers, env) = try await (providersTask, envTask)
            oauthProviders = providers
            envEntries = env
                .map { EnvEntry(key: $0.key, info: $0.value) }
                .sorted { $0.key < $1.key }
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    // MARK: Credentials

    func setEnvVar(key: String, value: String) async -> Bool {
        errorMessage = nil
        notice = nil
        do {
            try await client.setEnvVar(key: key, value: value)
            notice = "已儲存金鑰。"
            await load()
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func deleteEnvVar(key: String) async -> Bool {
        guard let baseURL else {
            errorMessage = HermesError.notConfigured.errorDescription
            return false
        }
        errorMessage = nil
        notice = nil
        do {
            try await client.deleteEnvVar(key: key, baseURL: baseURL, apiKey: apiKey)
            notice = "已刪除金鑰。"
            await load()
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func revealEnvVar(key: String) async -> String? {
        errorMessage = nil
        do {
            return try await client.revealEnvVar(key: key)
        } catch {
            errorMessage = HermesStore.describe(error)
            return nil
        }
    }

    /// The custom endpoints live behind their own route; a gateway without it
    /// must not take the whole screen down with it.
    func loadEndpoints() async {
        do {
            endpoints = try await client.customEndpoints()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func disconnect(providerID: String, mode: String = "disconnect") async {
        errorMessage = nil
        notice = nil
        do {
            try await client.disconnectOAuth(providerID: providerID, mode: mode)
            notice = "已中斷連線。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func saveEndpoint(_ update: SettingsCustomEndpointUpdate) async -> Bool {
        errorMessage = nil
        notice = nil
        do {
            endpoints = try await client.saveCustomEndpoint(update)
            notice = "已儲存端點。"
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func validateEndpoint(_ update: SettingsCustomEndpointUpdate) async -> SettingsCustomEndpointValidation? {
        errorMessage = nil
        do {
            return try await client.validateCustomEndpoint(update)
        } catch {
            errorMessage = HermesStore.describe(error)
            return nil
        }
    }

    func activateEndpoint(id: String) async {
        errorMessage = nil
        notice = nil
        do {
            try await client.activateCustomEndpoint(id: id)
            notice = "已切換到這個端點。"
            await loadEndpoints()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func deleteEndpoint(id: String) async {
        errorMessage = nil
        notice = nil
        do {
            _ = try await client.deleteCustomEndpoint(id: id)
            notice = "已刪除端點。"
            await loadEndpoints()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Model

/// The model screen's own state: the main slot and the per-task auxiliary
/// assignments, which the gateway writes through one route.
@MainActor
@Observable
final class ModelSettingsStore {
    private(set) var auxiliary: SettingsAuxiliaryModels?
    /// The model the gateway recommends for the provider in use.
    private(set) var recommended: RecommendedDefaultModel?
    /// The Mixture-of-Agents presets, for the summary row.
    private(set) var moaPresets: [String] = []
    private(set) var moaDefault: String?
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Load the screen's own data.
    ///
    /// `provider` is the provider in use: the gateway's recommendation for
    /// a freshly-authenticated provider is asked for it
    /// (apps/desktop/src/api/models.ts). That route and the MoA routes are
    /// optional on older gateways, so a failure there leaves the rest of
    /// the screen alone.
    func load(provider: String? = nil) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            auxiliary = try await client.auxiliaryModels()
        } catch {
            errorMessage = HermesStore.describe(error)
            auxiliary = nil
        }

        if let provider, !provider.isEmpty {
            recommended = try? await client.recommendedDefaultModel(provider: provider)
        } else {
            recommended = nil
        }

        if let moa = try? await client.moaModels() {
            moaPresets = (moa.presets ?? [:]).keys.sorted()
            moaDefault = moa.defaultPreset
        } else {
            moaPresets = []
            moaDefault = nil
        }
    }

    /// Assign the main model. The gateway refuses an expensive model until the
    /// caller confirms, so the answer carries the confirmation the screen asks
    /// for.
    @discardableResult
    func applyMain(provider: String, model: String, confirmed: Bool = false) async -> SettingsModelAssignmentResponse? {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await client.setModelAssignment(
                scope: "main",
                provider: provider,
                model: model,
                confirmExpensiveModel: confirmed
            )
            notice = response.ok == false ? nil : "已切換主要模型。"
            return response
        } catch {
            errorMessage = HermesStore.describe(error)
            return nil
        }
    }

    /// Assign one auxiliary task's model.
    @discardableResult
    func applyAuxiliary(
        task: String,
        provider: String,
        model: String,
        reasoningEffort: String?
    ) async -> Bool {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let response = try await client.setModelAssignment(
                scope: "auxiliary",
                provider: provider,
                model: model,
                task: task,
                reasoningEffort: reasoningEffort
            )
            if response.confirmRequired == true {
                errorMessage = response.confirmMessage ?? "這個模型可能會產生較高的費用。"
                return false
            }
            notice = "已儲存。"
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }
}

// MARK: - Advanced

/// The advanced screen's own state: where the agent's shell runs, and the
/// backend's own update state.
@MainActor
@Observable
final class AdvancedSettingsStore {
    private(set) var backends: SettingsTerminalBackends?
    private(set) var update: HermesUpdateCheck?
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            backends = try await client.terminalBackends()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func selectTerminalBackend(_ name: String) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.selectTerminalBackend(name: name)
            notice = "已切換終端後端。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func checkForUpdate() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            update = try await client.backendUpdateCheck(force: true)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func applyUpdate() async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let response = try await client.applyHermesUpdate()
            if let error = response.error, !error.isEmpty {
                errorMessage = error
            } else {
                notice = "更新已在後端啟動。"
            }
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Plugins

/// The plugins screen's own state: the plugin folders the gateway hosts.
@MainActor
@Observable
final class PluginsSettingsStore {
    private(set) var root: String?
    private(set) var plugins: [SettingsDesktopPluginEntries.Entry] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let root = try await client.desktopPluginsRoot()
            self.root = root
            plugins = try await client.desktopPlugins(path: root)
        } catch {
            // Desktop plugins are the native app's own surface
            // (`SurfacePolicy.desktop_plugins`); a gateway serving a browser
            // answers 404 and there is nothing to show.
            if !HermesError.isMissingFeature(error) {
                errorMessage = HermesStore.describe(error)
            }
            plugins = []
        }
    }
}

// MARK: - Memory

/// The memory screen's own state: the provider inventory, the built-in file
/// counts and the external provider's credential form.
@MainActor
@Observable
final class MemorySettingsStore {
    private(set) var status: SettingsMemoryStatus?
    private(set) var providerConfig: SettingsMemoryProviderConfig?
    private(set) var curator: CuratorStatus?
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let statusTask: SettingsMemoryStatus = client.memoryProviderStatus()
            async let curatorTask: CuratorStatus = client.curatorStatus()
            let (status, curator) = try await (statusTask, curatorTask)
            self.status = status
            self.curator = curator
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func loadProviderConfig(_ provider: String) async {
        errorMessage = nil
        do {
            providerConfig = try await client.memoryProviderConfig(provider: provider)
        } catch {
            errorMessage = HermesStore.describe(error)
            providerConfig = nil
        }
    }

    func selectProvider(_ provider: String) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.setMemoryProvider(name: provider)
            notice = "已切換記憶提供者。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func saveProviderConfig(_ provider: String, values: [String: String]) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.saveMemoryProviderConfig(provider: provider, values: values)
            notice = "已儲存設定。"
            await loadProviderConfig(provider)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func reset(target: String) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let deleted: [String] = try await client.resetMemory(target: target)
            notice = deleted.isEmpty ? "沒有可刪除的記憶檔。" : "已刪除：\(deleted.joined(separator: "、"))。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func setCuratorPaused(_ paused: Bool) async {
        errorMessage = nil
        do {
            try await client.setCuratorPaused(paused)
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Delegation

/// The delegation screen's own state: the backends and the two route blocks.
@MainActor
@Observable
final class DelegationSettingsStore {
    private(set) var routing: DelegationRouting?
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            routing = try await client.delegationRouting()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func selectBackend(_ name: String) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.selectDelegationBackend(name: name)
            notice = "已切換委派後端。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func saveModelMap(options: [DelegationRouting.ModelRoute], defaultRoute: String?) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.saveDelegationModelMap(options: options, defaultRoute: defaultRoute)
            notice = "已儲存模型路由。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func saveProfileRoutes(profiles: [DelegationRouting.ProfileRoute], defaultRoute: String?) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            try await client.saveDelegationProfileRoutes(profiles: profiles, defaultRoute: defaultRoute)
            notice = "已儲存設定檔路由。"
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Diagnostics

/// The diagnostics screen's own state: the log tail and the maintenance
/// actions the gateway runs in the background.
@MainActor
@Observable
final class DiagnosticsStore {
    /// The log levels the gateway's filter understands.
    static let levels = ["ALL", "DEBUG", "INFO", "WARNING", "ERROR"]

    /// The maintenance actions the gateway can run, with the action name the
    /// status endpoint is keyed by.
    struct MaintenanceAction: Identifiable, Hashable {
        let id: String
        let title: String
        let subtitle: String
        let systemImage: String
    }

    static let maintenanceActions: [MaintenanceAction] = [
        MaintenanceAction(
            id: "doctor", title: "健康檢查", subtitle: "hermes doctor",
            systemImage: "stethoscope"
        ),
        MaintenanceAction(
            id: "security-audit", title: "安全稽核", subtitle: "hermes security audit",
            systemImage: "lock.shield.fill"
        ),
        MaintenanceAction(
            id: "backup", title: "備份", subtitle: "hermes backup",
            systemImage: "archivebox.fill"
        ),
    ]

    private(set) var logs: [String] = []
    private(set) var logFile: String?
    private(set) var level: String = "ALL"
    private(set) var isLoading = false
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    private(set) var statuses: [String: SettingsActionStatus] = [:]

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func loadLogs() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let response = try await client.logs(lines: 300, level: level == "ALL" ? nil : level)
            logs = response.lines ?? []
            logFile = response.file
        } catch {
            errorMessage = HermesStore.describe(error)
            logs = []
        }
    }

    func setLevel(_ newLevel: String) async {
        level = newLevel
        await loadLogs()
    }

    func run(_ action: MaintenanceAction) async {
        isWorking = true
        errorMessage = nil
        notice = nil
        defer { isWorking = false }
        do {
            let response: SettingsActionResponse
            switch action.id {
            case "doctor": response = try await client.runSettingsDoctor()
            case "security-audit": response = try await client.runSettingsSecurityAudit()
            default: response = try await client.runSettingsBackup()
            }
            if let error = response.error, !error.isEmpty {
                errorMessage = error
            } else {
                notice = "\(action.title)已啟動。"
            }
            await poll(action.id)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Read one action's log tail.
    func poll(_ name: String) async {
        do {
            statuses[name] = try await client.actionLogStatus(name: name, lines: 200)
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Billing

/// The usage screen's own state: the plan the account is on, as the model
/// catalog reports it.
@MainActor
@Observable
final class BillingSettingsStore {
    private(set) var providers: [SettingsModelProvider] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            providers = try await client.modelOptionsIncludingUnconfigured()
        } catch {
            errorMessage = HermesStore.describe(error)
            providers = []
        }
    }

    /// The providers that carry a plan — the catalog only stamps one on the
    /// provider the subscription belongs to.
    var plannedProviders: [SettingsModelProvider] {
        providers.filter { $0.planUsage != nil }
    }
}
