import Foundation
import Observation

// MARK: - Model choice

/// One "provider · model" pair the routine editor can pick from.
struct AutoModelChoice: Identifiable, Hashable {
    var provider: String
    var model: String

    var id: String { "\(provider)/\(model)" }
    var label: String { provider.isEmpty ? model : "\(provider) · \(model)" }
}

// MARK: - Routines

/// The routines screen's own state.
///
/// The shared store keeps a copy of the cron list for the hub's badge; this
/// store owns the actions (pause, resume, trigger, cancel, delete) and the
/// reference data the editor needs, because those writes are not part of the
/// shared store's contract.
@MainActor
@Observable
final class RoutinesStore {

    private(set) var routines: [AutoRoutine] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// The routine an action is running for, so only that row shows progress.
    private(set) var busyJobID: String?
    private(set) var notice: String?

    // Editor reference data.
    private(set) var deliveryTargets: [AutoDeliveryTarget] = []
    private(set) var skills: [SkillInfo] = []
    private(set) var modelChoices: [AutoModelChoice] = []
    private(set) var profiles: [ProfileInfo] = []
    private(set) var blueprints: [AutoBlueprint] = []
    private(set) var isLoadingBlueprints = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    // MARK: Loading

    func load() async {
        isLoading = routines.isEmpty
        defer { isLoading = false }
        do {
            routines = try await client.cronRoutines()
            errorMessage = nil
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// The reference data the editor and the template gallery need. Each part
    /// fails on its own: a gateway without templates must not blank the form.
    func loadEditorData() async {
        async let targets = client.cronDeliveryTargets()
        async let skills = client.skills()
        async let options = client.modelOptions()
        async let profiles = client.profiles()

        deliveryTargets = (try? await targets) ?? deliveryTargets
        self.skills = (try? await skills) ?? self.skills
        self.profiles = (try? await profiles) ?? self.profiles
        modelChoices = Self.choices(from: (try? await options) ?? ModelOptionsResult())
    }

    func loadBlueprints(profile: String?) async {
        isLoadingBlueprints = true
        defer { isLoadingBlueprints = false }
        do {
            blueprints = try await client.cronBlueprints(profile: profile ?? "default")
            errorMessage = nil
        } catch {
            blueprints = []
            errorMessage = Self.describe(error)
        }
    }

    private static func choices(from options: ModelOptionsResult) -> [AutoModelChoice] {
        var output: [AutoModelChoice] = []
        for provider in options.providers ?? [] {
            for model in provider.models ?? [] {
                output.append(AutoModelChoice(provider: provider.slug, model: model))
            }
        }
        if output.isEmpty, let model = options.model {
            output.append(AutoModelChoice(provider: options.provider ?? "", model: model))
        }
        return output
    }

    // MARK: Actions

    func pause(_ routine: AutoRoutine) async {
        await perform(routine, action: "pause", message: "已暫停「\(routine.name)」")
    }

    func resume(_ routine: AutoRoutine) async {
        await perform(routine, action: "resume", message: "已恢復「\(routine.name)」")
    }

    /// Triggering waits for the whole job, so the row shows a spinner until
    /// the gateway answers with the finished attempt.
    func trigger(_ routine: AutoRoutine) async {
        await perform(routine, action: "trigger", message: "已執行「\(routine.name)」")
    }

    /// Asks the running attempt to stop; the ledger settles a moment later.
    func cancel(_ routine: AutoRoutine) async {
        busyJobID = routine.id
        defer { busyJobID = nil }
        do {
            let result = try await client.cancelCronJobRun(jobID: routine.id)
            notice = result.cancelled
                ? (result.detail ?? "已要求停止這次執行")
                : "這次執行已經結束"
            errorMessage = nil
        } catch {
            errorMessage = Self.describe(error)
        }
        await load()
    }

    func delete(_ routine: AutoRoutine) async {
        busyJobID = routine.id
        defer { busyJobID = nil }
        do {
            try await client.deleteCronJob(id: routine.id)
            routines.removeAll { $0.id == routine.id }
            notice = "已刪除「\(routine.name)」"
            errorMessage = nil
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    private func perform(_ routine: AutoRoutine, action: String, message: String) async {
        busyJobID = routine.id
        defer { busyJobID = nil }
        do {
            _ = try await client.cronAction(jobID: routine.id, action: action)
            notice = message
            errorMessage = nil
        } catch {
            errorMessage = Self.describe(error)
        }
        await load()
    }

    // MARK: Writing

    /// Creates a routine and puts it at the head of the list.
    @discardableResult
    func create(_ body: [String: HermesValue], profile: String? = nil) async -> AutoRoutine? {
        busyJobID = "new"
        defer { busyJobID = nil }
        do {
            let routine = try await client.createCronJob(body: body, profile: profile)
            routines.insert(routine, at: 0)
            notice = "已建立「\(routine.name)」"
            errorMessage = nil
            return routine
        } catch {
            errorMessage = Self.describe(error)
            return nil
        }
    }

    @discardableResult
    func update(
        id: String,
        updates: [String: HermesValue],
        profile: String? = nil
    ) async -> AutoRoutine? {
        busyJobID = id
        defer { busyJobID = nil }
        do {
            let routine = try await client.updateCronJob(id: id, updates: updates, profile: profile)
            if let index = routines.firstIndex(where: { $0.id == id }) {
                routines[index] = routine
            }
            notice = "已儲存「\(routine.name)」"
            errorMessage = nil
            return routine
        } catch {
            errorMessage = Self.describe(error)
            return nil
        }
    }

    func clearNotice() {
        notice = nil
    }

    static func describe(_ error: Error) -> String {
        HermesStore.describe(error)
    }
}

// MARK: - Routine runs

/// One routine, read fresh.
///
/// The list page's copy is good enough for a row; the detail screen needs the
/// scheduler's own bookkeeping (the latest attempt, the delivery outcome), so
/// it reads the job on its own.
@MainActor
@Observable
final class RoutineDetailStore {

    private(set) var routine: AutoRoutine?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    private(set) var isBusy = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load(id: String) async {
        isLoading = routine == nil
        defer { isLoading = false }
        do {
            routine = try await client.cronRoutine(id: id)
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func pause() async {
        await perform(action: "pause", message: "已暫停這個例程")
    }

    func resume() async {
        await perform(action: "resume", message: "已恢復這個例程")
    }

    func trigger() async {
        await perform(action: "trigger", message: "已執行這個例程")
    }

    func cancel() async {
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await client.cancelCronJobRun(jobID: routine?.id ?? "")
            notice = result.cancelled ? (result.detail ?? "已要求停止這次執行") : "這次執行已經結束"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await reload()
    }

    func delete() async -> Bool {
        guard let routine else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            try await client.deleteCronJob(id: routine.id)
            notice = "已刪除「\(routine.name)」"
            errorMessage = nil
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    private func perform(action: String, message: String) async {
        guard let routine else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await client.cronAction(jobID: routine.id, action: action)
            notice = message
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await reload()
    }

    private func reload() async {
        guard let id = routine?.id else { return }
        do {
            routine = try await client.cronRoutine(id: id)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func clearNotice() {
        notice = nil
    }
}

// MARK: - Routine runs

/// The sessions one routine produced.
@MainActor
@Observable
final class RoutineRunsStore {

    private(set) var runs: [SessionInfo] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var limit = 30

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load(jobID: String) async {
        isLoading = runs.isEmpty
        defer { isLoading = false }
        do {
            runs = try await client.cronRuns(jobID: jobID, limit: limit)
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func loadMore(jobID: String) async {
        limit += 30
        await load(jobID: jobID)
    }
}

// MARK: - Messaging

/// The messaging screen's own state.
///
/// Enabling a platform, writing its credentials and answering a pairing
/// request are writes the shared store does not own, so they live here.
@MainActor
@Observable
final class MessagingStore {

    private(set) var platforms: [AutoPlatform] = []
    private(set) var available: [AutoCatalogPlatform] = []
    /// The catalogue platform being installed, if any.
    private(set) var busyCatalogID: String?
    private(set) var pendingPairing: [AutoPairingUser] = []
    private(set) var approvedPairing: [AutoPairingUser] = []
    private(set) var relay: [AutoRelayPlatform] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    /// The platform whose save or test is in flight.
    private(set) var busyPlatformID: String?
    /// The outcome of the last connection test, per platform.
    private(set) var testResults: [String: AutoPlatformTest] = [:]
    /// The one-time relay code the user has to send to the shared bot.
    private(set) var relayCodes: [String: AutoRelayCode] = [:]

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        // The catalogue install takes minutes, so it needs its own transport.
        await MessagingCatalogREST.shared.configure(
            baseURL: settings.normalizedServerURL,
            apiKey: settings.apiKey
        )
    }

    /// Install a platform from the messaging catalogue.
    ///
    /// The gateway clones the plugin and resolves its dependencies, so this
    /// takes minutes (apps/desktop/src/api/messaging.ts).
    func installFromCatalog(_ platform: AutoCatalogPlatform) async {
        guard busyCatalogID == nil else { return }
        busyCatalogID = platform.id
        errorMessage = nil
        notice = nil
        defer { busyCatalogID = nil }
        do {
            let result = try await client.installMessagingCatalogPlatform(name: platform.id)
            if result.ok {
                notice = result.pluginName.map { "已安裝 \($0)。" } ?? "已安裝這個平台。"
                await load()
            } else {
                errorMessage = result.error
                    ?? result.installCommand.map { "安裝沒有完成：\($0)" }
                    ?? "這個平台沒有安裝成功。"
            }
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func load() async {
        isLoading = platforms.isEmpty
        defer { isLoading = false }
        do {
            let response = try await client.messagingPlatformsFull()
            platforms = (response.platforms ?? []).map(AutoPlatform.init(info:))
            available = response.available ?? []
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await loadPairing()
        await loadRelay()
    }

    func loadPairing() async {
        do {
            let pairing = try await client.pairing()
            pendingPairing = pairing.pending
            approvedPairing = pairing.approved
        } catch {
            // The pairing list is a second read; a gateway without it must not
            // take the platform list down with it.
            pendingPairing = []
            approvedPairing = []
        }
    }

    func loadRelay() async {
        do {
            relay = try await client.relayLinks()
        } catch {
            relay = []
        }
    }

    func setEnabled(_ platform: AutoPlatform, enabled: Bool) async {
        busyPlatformID = platform.id
        defer { busyPlatformID = nil }
        do {
            let result = try await client.updateMessagingPlatform(
                id: platform.id,
                enabled: enabled,
                env: [:],
                clearEnv: []
            )
            apply(result, to: platform.id)
            notice = enabled ? "已啟用 \(platform.name)" : "已停用 \(platform.name)"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await load()
    }

    /// Writes the platform's credentials and its switch in one request.
    func save(platform: AutoPlatform, env: [String: String], clearEnv: [String], enabled: Bool?) async {
        busyPlatformID = platform.id
        defer { busyPlatformID = nil }
        do {
            let result = try await client.updateMessagingPlatform(
                id: platform.id,
                enabled: enabled,
                env: env,
                clearEnv: clearEnv
            )
            apply(result, to: platform.id)
            notice = "已儲存 \(platform.name) 的設定"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await load()
    }

    func test(_ platform: AutoPlatform) async {
        busyPlatformID = platform.id
        defer { busyPlatformID = nil }
        do {
            let result = try await client.testMessagingPlatform(id: platform.id)
            testResults[platform.id] = result
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func approve(_ user: AutoPairingUser) async {
        busyPlatformID = user.platform
        defer { busyPlatformID = nil }
        do {
            try await client.approvePairing(
                platform: user.platform,
                requestID: user.requestID ?? user.userID,
                profile: nil
            )
            notice = "已允許 \(user.displayName)"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await loadPairing()
    }

    func revoke(_ user: AutoPairingUser) async {
        busyPlatformID = user.platform
        defer { busyPlatformID = nil }
        do {
            try await client.revokePairing(
                platform: user.platform,
                userID: user.userID,
                profile: nil
            )
            notice = "已撤回 \(user.displayName)"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await loadPairing()
    }

    func requestRelayCode(platform: String) async {
        busyPlatformID = platform
        defer { busyPlatformID = nil }
        do {
            let code = try await client.requestRelayLink(platform: platform)
            relayCodes[platform] = code
            notice = "已產生連結碼，請在聊天中傳送給機器人"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func unlink(platform: String, account: AutoRelayAccount) async {
        busyPlatformID = platform
        defer { busyPlatformID = nil }
        do {
            try await client.unlinkRelayAccount(
                platform: platform,
                platformUserID: account.platformUserID
            )
            notice = "已解除 \(account.label) 的連結"
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await loadRelay()
    }

    /// Folds the gateway's own answer back into the row it belongs to.
    private func apply(_ result: AutoMessagingUpdate, to platformID: String) {
        guard let index = platforms.firstIndex(where: { $0.id == platformID }) else { return }
        if let state = result.liveState, !state.isEmpty {
            platforms[index].state = state
        } else if result.hotServed {
            platforms[index].state = "connected"
        }
        if let detail = result.liveDetail, !detail.isEmpty {
            platforms[index].errorMessage = detail
        }
    }

    func clearNotice() {
        notice = nil
    }
}

// MARK: - Webhooks

/// The webhooks screen's own state.
@MainActor
@Observable
final class WebhooksStore {

    private(set) var state: AutoWebhookState?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    /// The secret a fresh subscription was given — shown once, never again.
    private(set) var revealedSecret: String?
    private(set) var busyName: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = state == nil
        defer { isLoading = false }
        do {
            state = try await client.webhookState()
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Turning the receiver on restarts the gateway, so the answer says when
    /// a manual restart is still owed.
    func enable() async {
        busyName = "webhook"
        defer { busyName = nil }
        do {
            let result = try await client.enableWebhooks()
            notice = result.needsRestart
                ? "已啟用 Webhook 接收器，閘道需要重新啟動才會生效"
                : "已啟用 Webhook 接收器"
            errorMessage = nil
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func create(_ body: [String: HermesValue]) async -> Bool {
        busyName = "new"
        defer { busyName = nil }
        do {
            let result = try await client.createWebhook(body: body)
            revealedSecret = result.secret.isEmpty ? nil : result.secret
            notice = "已建立訂閱「\(result.route.name)」"
            errorMessage = nil
            await load()
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func setEnabled(_ subscription: AutoWebhook, enabled: Bool) async {
        busyName = subscription.name
        defer { busyName = nil }
        do {
            try await client.setWebhookEnabled(name: subscription.name, enabled: enabled)
            notice = enabled ? "已啟用「\(subscription.name)」" : "已停用「\(subscription.name)」"
            errorMessage = nil
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func delete(_ subscription: AutoWebhook) async {
        busyName = subscription.name
        defer { busyName = nil }
        do {
            try await client.deleteWebhook(name: subscription.name)
            notice = "已刪除「\(subscription.name)」"
            errorMessage = nil
            await load()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func clearNotice() {
        notice = nil
    }

    func clearRevealedSecret() {
        revealedSecret = nil
    }
}

// MARK: - Inbox

/// The inbox: the scheduled runs whose results are waiting for the user.
///
/// The gateway's own inbox RPC is not on the REST surface, so the list is
/// read the way the desktop reads it — every routine's runs — and grouped by
/// the routine that produced them.
@MainActor
@Observable
final class InboxStore {

    private(set) var groups: [AutoInboxGroup] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = groups.isEmpty
        defer { isLoading = false }
        do {
            let routines = try await client.cronRoutines()
            var collected: [AutoInboxGroup] = []
            for routine in routines {
                let runs = (try? await client.cronRuns(jobID: routine.id, limit: 20)) ?? []
                let waiting = runs.map { AutoInboxItem(run: $0, routine: routine) }
                guard !waiting.isEmpty else { continue }
                collected.append(AutoInboxGroup(routine: routine, items: waiting))
            }
            groups = collected
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Marks a run seen. The gateway keeps the unread watermark on the
    /// session, so the next refresh reads it back.
    func markRead(_ item: AutoInboxItem) async {
        guard item.unread else { return }
        do {
            try await client.mutateSession(id: item.sessionID, body: ["unread": .bool(false)])
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
        await load()
    }

    /// The session behind a run, read straight from the gateway — the shared
    /// store's list page does not necessarily carry a scheduled run.
    func session(id: String) async throws -> SessionInfo {
        try await client.session(id: id)
    }

    func clearNotice() {
        notice = nil
    }
}

/// The runs one routine left behind.
struct AutoInboxGroup: Identifiable, Hashable {
    var routine: AutoRoutine
    var items: [AutoInboxItem]

    var id: String { routine.id }
}

// MARK: - Starmap

/// The memory graph's own state.
@MainActor
@Observable
final class StarmapStore {

    private(set) var graph: AutoStarmap?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    /// The node whose full text is open.
    private(set) var openNode: AutoLearningNode?
    private(set) var isLoadingNode = false
    private(set) var nodeError: String?
    private(set) var isSavingNode = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func load() async {
        isLoading = graph == nil
        defer { isLoading = false }
        do {
            graph = try await client.starmap()
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Reads the whole text of one node — the graph only carries its label.
    func openNodeDetail(id: String) async {
        isLoadingNode = true
        nodeError = nil
        defer { isLoadingNode = false }
        do {
            openNode = try await client.learningNode(id: id)
        } catch {
            openNode = nil
            nodeError = HermesStore.describe(error)
        }
    }

    func closeNodeDetail() {
        openNode = nil
        nodeError = nil
    }

    func saveNode(id: String, content: String) async -> Bool {
        isSavingNode = true
        defer { isSavingNode = false }
        do {
            try await client.updateLearningNode(id: id, content: content)
            notice = "已儲存這個記憶"
            errorMessage = nil
            await load()
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    func clearNotice() {
        notice = nil
    }
}

// MARK: - Command centre

/// The command centre's own state: the four panels of the desktop's overlay.
@MainActor
@Observable
final class CommandCenterStore {

    private(set) var sessions: [SessionInfo] = []
    private(set) var status: StatusResponse?
    private(set) var logs: [String] = []
    private(set) var usage: AutoUsage?
    private(set) var curator: CuratorStatus?
    private(set) var memory: MemoryStatus?
    private(set) var updateCheck: AutoUpdateCheck?
    private(set) var actionStatus: AutoActionStatus?
    /// The shareable diagnostics the gateway uploaded, with its links.
    private(set) var debugShare: DebugShareResponse?

    private(set) var isLoadingSessions = false
    private(set) var isLoadingSystem = false
    private(set) var isLoadingUsage = false
    private(set) var isLoadingMaintenance = false
    private(set) var isSharingDebug = false
    private(set) var debugShareError: String?
    private(set) var errorMessage: String?
    private(set) var notice: String?
    private(set) var usageDays = 30

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        // The debug share waits for the paste service, so it has its own
        // transport with the desktop's two-minute budget.
        await OpsREST.shared.configure(
            baseURL: settings.normalizedServerURL,
            apiKey: settings.apiKey
        )
    }

    // MARK: Panels

    func loadSessions() async {
        isLoadingSessions = true
        defer { isLoadingSessions = false }
        do {
            let page = try await client.sessions(limit: 40)
            sessions = page.sessions ?? []
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func loadSystem() async {
        isLoadingSystem = true
        defer { isLoadingSystem = false }
        do {
            async let status = client.status()
            async let logs = client.logs(lines: 200)
            let (nextStatus, nextLogs) = try await (status, logs)
            self.status = nextStatus
            self.logs = nextLogs.lines ?? []
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func loadUsage(days: Int? = nil) async {
        if let days { usageDays = days }
        isLoadingUsage = true
        defer { isLoadingUsage = false }
        do {
            usage = try await client.usageAnalytics(days: usageDays)
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func loadMaintenance() async {
        isLoadingMaintenance = true
        defer { isLoadingMaintenance = false }
        async let curator = client.curatorStatus()
        async let memory = client.memoryStatus()
        self.curator = try? await curator
        self.memory = try? await memory
    }

    func checkUpdate() async {
        do {
            updateCheck = try await client.hermesUpdateCheck()
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    // MARK: Actions

    func restartGateway() async {
        await spawn { try await self.client.restartGateway() }
    }

    func runDoctor() async {
        await spawn { try await self.client.runDoctor() }
    }

    func runSecurityAudit() async {
        await spawn { try await self.client.runSecurityAudit() }
    }

    func runBackup() async {
        await spawn { try await self.client.runBackup() }
    }

    /// Upload the allowlisted diagnostics summary and keep its links.
    ///
    /// The desktop asks for consent before the upload and only then calls
    /// the route (apps/desktop/src/app/command-center/maintenance.tsx), so
    /// this is called after the reader agreed.
    func shareDebug() async {
        isSharingDebug = true
        debugShareError = nil
        debugShare = nil
        defer { isSharingDebug = false }
        do {
            debugShare = try await OpsREST.shared.debugShare()
            notice = "診斷報告已上傳。"
        } catch {
            debugShareError = HermesStore.describe(error)
        }
    }

    func runCurator() async {
        await spawn { try await self.client.automationRunCurator() }
    }

    /// Starts a background action and tails its log.
    private func spawn(_ start: @escaping () async throws -> AutoActionHandle) async {
        isLoadingMaintenance = true
        defer { isLoadingMaintenance = false }
        do {
            let handle = try await start()
            notice = "已開始「\(handle.name)」"
            errorMessage = nil
            await tail(name: handle.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Follows an action until it stops, the way the desktop's activity rail
    /// does; the log arrives line by line.
    func tail(name: String) async {
        for _ in 0..<40 {
            do {
                let status = try await client.automationActionStatus(name: name, lines: 200)
                actionStatus = status
                if !status.running { return }
            } catch {
                errorMessage = HermesStore.describe(error)
                return
            }
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    func setCuratorPaused(_ paused: Bool) async {
        do {
            try await client.automationSetCuratorPaused(paused)
            curator = try await client.curatorStatus()
            errorMessage = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func resetMemory(target: String) async {
        do {
            let result = try await client.automationResetMemory(target: target)
            notice = result.deleted.isEmpty
                ? "沒有需要清除的檔案"
                : "已清除：\(result.deleted.joined(separator: "、"))"
            errorMessage = nil
            memory = try await client.memoryStatus()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func clearNotice() {
        notice = nil
    }
}
