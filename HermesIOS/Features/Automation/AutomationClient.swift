import Foundation

// MARK: - Conformance
//
// The loose records in `AutomationModels.swift` carry a hand-written
// `init(from:)`, but they do not declare the conformance. The screens decode
// them straight out of a gateway response, so the conformance is declared
// here — the folder that needs it — instead of in the shared model file.

extension AutoRoutine: Decodable {}
extension AutoExecution: Decodable {}
extension AutoPlatform: Decodable {}
extension AutoEnvVar: Decodable {}
extension AutoPairingUser: Decodable {}
extension AutoRelayPlatform: Decodable {}
extension AutoRelayAccount: Decodable {}
extension AutoRelayCode: Decodable {}
extension AutoPlatformTest: Decodable {}
extension AutoWebhookState: Decodable {}
extension AutoWebhook: Decodable {}
extension AutoWebhookEnableResult: Decodable {}
extension AutoStarmap: Decodable {}
extension AutoStarmapNode: Decodable {}
extension AutoStarmapEdge: Decodable {}
extension AutoStarmapCluster: Decodable {}
extension AutoStarmapCard: Decodable {}
extension AutoLearningNode: Decodable {}
extension AutoDeliveryTarget: Decodable {}
extension AutoCronCancelResult: Decodable {}
extension AutoBlueprint: Decodable {}
extension AutoCatalogPlatform: Decodable {}

// MARK: - Endpoints
//
// Every path below is one the desktop's own client calls, so the phone reads
// and writes the same records the desktop does. The desktop file that
// justifies each call is named above it.

extension HermesClient {

    // MARK: Routines — apps/desktop/src/api/cron.ts

    /// The whole routine list, read as the loose record so the scheduler's
    /// bookkeeping (the latest execution, the schedule kind) survives.
    func cronRoutines() async throws -> [AutoRoutine] {
        try await get("/api/cron/jobs")
    }

    /// One routine, read fresh so the detail screen sees the scheduler's own
    /// bookkeeping rather than the list page's copy.
    func cronRoutine(id: String) async throws -> AutoRoutine {
        try await get("/api/cron/jobs/\(id.pathEscaped)")
    }

    /// Where a routine may deliver its result on this machine.
    func cronDeliveryTargets() async throws -> [AutoDeliveryTarget] {
        struct Response: Decodable { var targets: [AutoDeliveryTarget]? }
        let response: Response = try await get("/api/cron/delivery-targets")
        return response.targets ?? []
    }

    /// Creates a routine. The owning profile rides in the query — the create
    /// payload has no profile field, because the backend reads the scope.
    func createCronJob(
        body: [String: HermesValue],
        profile: String? = nil
    ) async throws -> AutoRoutine {
        var query: [URLQueryItem] = []
        if let profile, !profile.isEmpty {
            query.append(URLQueryItem(name: "profile", value: profile))
        }
        return try await post("/api/cron/jobs", body: body, query: query)
    }

    /// The router stores the edits under an `updates` envelope.
    func updateCronJob(
        id: String,
        updates: [String: HermesValue],
        profile: String? = nil
    ) async throws -> AutoRoutine {
        var query: [URLQueryItem] = []
        if let profile, !profile.isEmpty {
            query.append(URLQueryItem(name: "profile", value: profile))
        }
        return try await put("/api/cron/jobs/\(id.pathEscaped)", body: ["updates": .object(updates)], query: query)
    }

    func deleteCronJob(id: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete("/api/cron/jobs/\(id.pathEscaped)")
        _ = response
    }

    /// The cancel endpoint answers with its own receipt, not with the job.
    func cancelCronJobRun(jobID: String) async throws -> AutoCronCancelResult {
        try await post("/api/cron/jobs/\(jobID.pathEscaped)/cancel")
    }

    /// The template gallery the gateway serves per profile.
    func cronBlueprints(profile: String) async throws -> [AutoBlueprint] {
        struct Response: Decodable { var blueprints: [AutoBlueprint]? }
        let response: Response = try await get(
            "/api/cron/blueprints",
            query: [URLQueryItem(name: "profile", value: profile)]
        )
        return response.blueprints ?? []
    }

    func instantiateCronBlueprint(
        key: String,
        values: [String: String],
        profile: String
    ) async throws -> AutoRoutine {
        var body: [String: HermesValue] = ["blueprint": .string(key)]
        if !values.isEmpty {
            body["values"] = .object(values.mapValues { .string($0) })
        }
        return try await post(
            "/api/cron/blueprints/instantiate",
            body: body,
            query: [URLQueryItem(name: "profile", value: profile)]
        )
    }

    // MARK: Messaging — apps/desktop/src/api/messaging.ts

    /// The platform list together with the catalogue entries that could be added.
    func messagingPlatformsFull() async throws -> AutoMessagingPlatforms {
        try await get("/api/messaging/platforms")
    }

    /// Saves a platform's switch and its credentials in one write.
    func updateMessagingPlatform(
        id: String,
        enabled: Bool?,
        env: [String: String],
        clearEnv: [String]
    ) async throws -> AutoMessagingUpdate {
        var body: [String: HermesValue] = [:]
        if let enabled { body["enabled"] = .bool(enabled) }
        if !env.isEmpty { body["env"] = .object(env.mapValues { .string($0) }) }
        if !clearEnv.isEmpty { body["clear_env"] = .array(clearEnv.map { .string($0) }) }
        return try await put("/api/messaging/platforms/\(id.pathEscaped)", body: body)
    }

    func testMessagingPlatform(id: String) async throws -> AutoPlatformTest {
        try await post("/api/messaging/platforms/\(id.pathEscaped)/test")
    }

    // MARK: Telegram quick setup — apps/desktop/src/api/messaging.ts

    /// Ask the pairing service for a Telegram bot.
    ///
    /// The desktop's "Quick setup" (apps/desktop/src/app/messaging/telegram-qr-setup.tsx)
    /// shows the returned QR and waits for Telegram to confirm it.
    func startTelegramOnboarding(botName: String? = nil) async throws -> TelegramOnboardingStart {
        var body: [String: HermesValue] = [:]
        if let botName, !botName.isEmpty {
            body["bot_name"] = .string(botName)
        }
        return try await post("/api/messaging/telegram/onboarding/start", body: body)
    }

    /// Where the pairing stands.
    func telegramOnboardingStatus(pairingID: String) async throws -> TelegramOnboardingStatus {
        do {
            return try await get("/api/messaging/telegram/onboarding/\(pairingID.pathEscaped)")
        } catch {
            // A pairing that expired or was claimed answers 410, and that is
            // final: the reader has to start a new one.
            if Self.isTerminalTelegramError(error) {
                throw TelegramOnboardingError.expired
            }
            throw error
        }
    }

    /// Write the token and the allowlist, and let the gateway restart itself.
    func applyTelegramOnboarding(pairingID: String, allowedUserIDs: [String]) async throws -> TelegramOnboardingApply {
        let body: [String: HermesValue] = [
            "allowed_user_ids": .array(allowedUserIDs.map { .string($0) }),
        ]
        return try await post("/api/messaging/telegram/onboarding/\(pairingID.pathEscaped)/apply", body: body)
    }

    /// Give up on a pairing.
    func cancelTelegramOnboarding(pairingID: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete("/api/messaging/telegram/onboarding/\(pairingID.pathEscaped)")
        _ = response
    }

    /// A 410 means the pairing is gone for good (expired or claimed).
    static func isTerminalTelegramError(_ error: Error) -> Bool {
        if case HermesError.server(let status, _) = error {
            return status == 410
        }
        let message = (error as? HermesError)?.errorDescription ?? String(describing: error)
        return message.contains("410")
            && (message.lowercased().contains("expired")
                || message.lowercased().contains("claimed")
                || message.lowercased().contains("gone"))
    }

    /// The accounts linked to the shared bot, per platform.
    func relayLinks() async throws -> [AutoRelayPlatform] {
        struct Response: Decodable { var platforms: [AutoRelayPlatform]? }
        let response: Response = try await get("/api/messaging/relay")
        return response.platforms ?? []
    }

    /// Mints the one-time code the user sends to the shared bot.
    func requestRelayLink(platform: String) async throws -> AutoRelayCode {
        try await post("/api/messaging/relay/\(platform.pathEscaped)/link")
    }

    func relayLinkState(code: String) async throws -> AutoRelayLinkState {
        try await get("/api/messaging/relay/link/\(code.pathEscaped)")
    }

    func unlinkRelayAccount(platform: String, platformUserID: String) async throws {
        struct Ok: Decodable { var unlinked: Bool? }
        let response: Ok = try await delete(
            "/api/messaging/relay/\(platform.pathEscaped)/accounts/\(platformUserID.pathEscaped)"
        )
        _ = response
    }

    /// Who may talk to the bot, and who asked to.
    func pairing() async throws -> (pending: [AutoPairingUser], approved: [AutoPairingUser]) {
        struct Response: Decodable {
            var pending: [AutoPairingUser]?
            var approved: [AutoPairingUser]?
        }
        let response: Response = try await get("/api/pairing")
        return (response.pending ?? [], response.approved ?? [])
    }

    /// The profile rides in the body, not the query — the request scope alone
    /// would approve into the wrong profile's store.
    func approvePairing(platform: String, requestID: String, profile: String?) async throws {
        var body: [String: HermesValue] = [
            "platform": .string(platform),
            "request_id": .string(requestID),
        ]
        if let profile { body["profile"] = .string(profile) }
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post("/api/pairing/approve", body: body)
        _ = response
    }

    func revokePairing(platform: String, userID: String, profile: String?) async throws {
        var body: [String: HermesValue] = [
            "platform": .string(platform),
            "user_id": .string(userID),
        ]
        if let profile { body["profile"] = .string(profile) }
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post("/api/pairing/revoke", body: body)
        _ = response
    }

    // MARK: Webhooks — apps/desktop/src/app/webhooks/index.tsx

    func webhookState() async throws -> AutoWebhookState {
        try await get("/api/webhooks")
    }

    /// Turning the receiver on may need a gateway restart; the answer says so.
    func enableWebhooks() async throws -> AutoWebhookEnableResult {
        try await post("/api/webhooks/enable")
    }

    func createWebhook(body: [String: HermesValue]) async throws -> AutoWebhookCreateResult {
        try await post("/api/webhooks", body: body)
    }

    func deleteWebhook(name: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete("/api/webhooks/\(name.pathEscaped)")
        _ = response
    }

    func setWebhookEnabled(name: String, enabled: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/webhooks/\(name.pathEscaped)/enabled",
            body: ["enabled": .bool(enabled)]
        )
        _ = response
    }

    // MARK: Memory graph — apps/desktop/src/app/starmap

    /// The whole graph, read as the loose record the gateway sends.
    func starmap() async throws -> AutoStarmap {
        try await get("/api/learning/graph")
    }

    /// The full text of one node.
    func learningNode(id: String) async throws -> AutoLearningNode {
        try await get("/api/learning/node", query: [URLQueryItem(name: "id", value: id)])
    }

    /// Rewrites a node's content. The endpoint refuses an empty body, so the
    /// caller must send the whole text back.
    func updateLearningNode(id: String, content: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var message: String? }
        let response: Ok = try await put(
            "/api/learning/node",
            body: ["id": .string(id), "content": .string(content)]
        )
        _ = response
    }

    // MARK: Command centre — apps/desktop/src/app/command-center
    //
    // The Settings screen owns the canonical names for the shared maintenance
    // verbs, so the ones this screen needs carry an `automation` prefix.

    /// The tail of a spawned action.
    func automationActionStatus(name: String, lines: Int = 200) async throws -> AutoActionStatus {
        try await get(
            "/api/actions/\(name.pathEscaped)/status",
            query: [URLQueryItem(name: "lines", value: String(lines))]
        )
    }

    func restartGateway() async throws -> AutoActionHandle {
        try await post("/api/gateway/restart")
    }

    func runDoctor() async throws -> AutoActionHandle {
        try await post("/api/ops/doctor")
    }

    func runSecurityAudit() async throws -> AutoActionHandle {
        try await post("/api/ops/security-audit")
    }

    /// The request body is optional but the router still expects one.
    func runBackup() async throws -> AutoActionHandle {
        try await post("/api/ops/backup", body: [:])
    }

    func automationRunCurator() async throws -> AutoActionHandle {
        try await post("/api/curator/run")
    }

    func automationSetCuratorPaused(_ paused: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put("/api/curator/paused", body: ["paused": .bool(paused)])
        _ = response
    }

    func automationResetMemory(target: String) async throws -> AutoMemoryReset {
        try await post("/api/memory/reset", body: ["target": .string(target)])
    }

    /// Token and cost usage over a window.
    func usageAnalytics(days: Int = 30) async throws -> AutoUsage {
        try await get("/api/analytics/usage", query: [URLQueryItem(name: "days", value: String(days))])
    }

    /// The release the gateway would install.
    func hermesUpdateCheck(force: Bool = false) async throws -> AutoUpdateCheck {
        var query: [URLQueryItem] = []
        if force { query.append(URLQueryItem(name: "force", value: "1")) }
        return try await get("/api/hermes/update/check", query: query)
    }
}
