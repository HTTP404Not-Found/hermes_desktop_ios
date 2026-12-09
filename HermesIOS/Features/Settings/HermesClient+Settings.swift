import Foundation

/// The endpoints the settings screens read and write.
///
/// The shared client covers what the chat surfaces need; everything past that
/// lives here so the shared layer stays untouched. Every path mirrors the
/// desktop's own client — the file each call comes from is named beside it.
extension HermesClient {

    // MARK: - Config record

    /// `GET /api/config` — the whole config record as the gateway's own
    /// key → value map. The shared `HermesConfig` carries only the keys the
    /// chat surfaces read; the settings screens need every one of them.
    /// Desktop: `api/config.ts` → `getHermesConfigRecord`.
    func configRecord() async throws -> [String: FlexibleValue] {
        try await get("/api/config")
    }

    /// `GET /api/config/schema` — the fields this gateway version understands.
    /// Desktop: `api/config.ts` → `getHermesConfigSchema`.
    func configSchema() async throws -> SettingsConfigSchema {
        try await get("/api/config/schema")
    }

    /// `GET /api/config/defaults` — the record a reset writes back.
    /// Desktop: `api/config.ts` → `getHermesConfigDefaults`.
    func configDefaults() async throws -> [String: FlexibleValue] {
        try await get("/api/config/defaults")
    }

    /// `PUT /api/config` — the gateway reads the record under a `config` key,
    /// which the shared `saveConfig` helper does not wrap.
    /// Desktop: `api/config.ts` → `saveHermesConfig`.
    func saveSettingsConfig(_ record: [String: HermesValue]) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put("/api/config", body: ["config": .object(record)])
        _ = response
    }

    // MARK: - Env vars

    /// `DELETE /api/env` — remove a stored credential.
    /// Desktop: `api/config.ts` → `deleteEnvVar`.
    ///
    /// The gateway reads the key from the request body and the shared client's
    /// delete helper sends none, so this request is issued here with the
    /// credentials the settings store holds.
    func deleteEnvVar(key: String, baseURL: URL, apiKey: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/env"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            // One header only — a bearer makes the gate ignore the session token.
            request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
        }
        request.httpBody = try HermesCoding.encoder.encode(["key": .string(key)] as [String: HermesValue])

        let (data, response) = try await HermesUncachedSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("無效的回應") }
        if http.statusCode == 401, HermesGateResponse.namesSessionRefusal(data) {
            throw HermesError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// `POST /api/env/reveal` — the plaintext behind a masked credential.
    /// Desktop: `api/config.ts` → `revealEnvVar`.
    func revealEnvVar(key: String) async throws -> String {
        struct Revealed: Decodable { var key: String?; var value: String? }
        let response: Revealed = try await post("/api/env/reveal", body: ["key": .string(key)])
        return response.value ?? ""
    }

    /// `POST /api/providers/validate` — check a credential against its
    /// provider before it is stored.
    /// Desktop: `api/config.ts` → `validateProviderCredential`.
    func validateProviderCredential(
        key: String,
        value: String,
        apiKey: String = ""
    ) async throws -> ProviderValidationResponse {
        try await post(
            "/api/providers/validate",
            body: ["key": .string(key), "value": .string(value), "api_key": .string(apiKey)]
        )
    }

    // MARK: - Custom endpoints

    /// `GET /api/providers/custom-endpoints`.
    /// Desktop: `api/config.ts` → `getCustomEndpoints`.
    func customEndpoints() async throws -> SettingsCustomEndpoints {
        try await get("/api/providers/custom-endpoints")
    }

    /// `POST /api/providers/custom-endpoints`.
    /// Desktop: `api/config.ts` → `saveCustomEndpoint`.
    @discardableResult
    func saveCustomEndpoint(_ update: SettingsCustomEndpointUpdate) async throws -> SettingsCustomEndpoints {
        try await post("/api/providers/custom-endpoints", body: update.wireBody)
    }

    /// `POST /api/providers/custom-endpoints/validate` — the model discovery a
    /// base URL answers with.
    /// Desktop: `api/config.ts` → `validateCustomEndpoint`.
    func validateCustomEndpoint(
        _ update: SettingsCustomEndpointUpdate
    ) async throws -> SettingsCustomEndpointValidation {
        try await post("/api/providers/custom-endpoints/validate", body: update.wireBody)
    }

    /// `POST /api/providers/custom-endpoints/{id}/activate`.
    /// Desktop: `api/config.ts` → `activateCustomEndpoint`.
    func activateCustomEndpoint(id: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post("/api/providers/custom-endpoints/\(id.pathEscaped)/activate")
        _ = response
    }

    /// `DELETE /api/providers/custom-endpoints/{id}`.
    /// Desktop: `api/config.ts` → `deleteCustomEndpoint`.
    func deleteCustomEndpoint(id: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete("/api/providers/custom-endpoints/\(id.pathEscaped)")
        _ = response
    }

    // MARK: - OAuth

    /// `GET /api/providers/oauth` — every OAuth-capable provider with its
    /// status. Desktop: `api/config.ts` → `listOAuthProviders`.
    func oauthProviders() async throws -> [OAuthProviderInfo] {
        let response: SettingsOAuthProviders = try await get("/api/providers/oauth")
        return response.providers ?? []
    }

    /// `POST /api/providers/oauth/{id}/start` — begin a sign-in.
    /// Desktop: `api/config.ts` → `startOAuthLogin`.
    func startOAuth(providerID: String) async throws -> OAuthStartResponse {
        try await post("/api/providers/oauth/\(providerID.pathEscaped)/start")
    }

    /// `POST /api/providers/oauth/{id}/submit` — hand a pasted code back.
    /// Desktop: `api/config.ts` → `submitOAuthCode`.
    func submitOAuth(providerID: String, sessionID: String, code: String) async throws -> OAuthSubmitResponse {
        try await post(
            "/api/providers/oauth/\(providerID.pathEscaped)/submit",
            body: ["session_id": .string(sessionID), "code": .string(code)]
        )
    }

    /// `GET /api/providers/oauth/{id}/poll/{sessionId}` — one sign-in poll.
    /// Desktop: `api/config.ts` → `pollOAuthSession`.
    func pollOAuth(
        providerID: String,
        sessionID: String,
        wait: Int = 0
    ) async throws -> OAuthPollResponse {
        var query: [URLQueryItem] = []
        if wait > 0 { query.append(URLQueryItem(name: "wait", value: String(wait))) }
        return try await get(
            "/api/providers/oauth/\(providerID.pathEscaped)/poll/\(sessionID.pathEscaped)",
            query: query
        )
    }

    /// `DELETE /api/providers/oauth/{id}` — sign out or disconnect.
    /// Desktop: `api/config.ts` → `disconnectOAuthProvider`.
    func disconnectOAuth(providerID: String, mode: String = "disconnect") async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete(
            "/api/providers/oauth/\(providerID.pathEscaped)",
            query: [URLQueryItem(name: "mode", value: mode)]
        )
        _ = response
    }

    /// `DELETE /api/providers/oauth/sessions/{id}` — abandon a sign-in.
    /// Desktop: `api/config.ts` → `cancelOAuthSession`.
    func cancelOAuthSession(sessionID: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await delete("/api/providers/oauth/sessions/\(sessionID.pathEscaped)")
        _ = response
    }

    // MARK: - Models

    /// `GET /api/model/auxiliary` — the per-task model assignments.
    /// Desktop: `api/models.ts` → `getAuxiliaryModels`.
    func auxiliaryModels() async throws -> SettingsAuxiliaryModels {
        try await get("/api/model/auxiliary")
    }

    /// `POST /api/model/set` — assign a model to the main slot or to one
    /// auxiliary task. The gateway requires the scope, so the shared
    /// `setModel(provider:model:)` — which omits it — cannot be used here.
    /// Desktop: `api/models.ts` → `setModelAssignment`.
    func setModelAssignment(
        scope: String,
        provider: String,
        model: String,
        task: String = "",
        reasoningEffort: String? = nil,
        baseUrl: String = "",
        confirmExpensiveModel: Bool = false
    ) async throws -> SettingsModelAssignmentResponse {
        var body: [String: HermesValue] = [
            "scope": .string(scope),
            "provider": .string(provider),
            "model": .string(model),
            "task": .string(task),
            "confirm_expensive_model": .bool(confirmExpensiveModel),
        ]
        if let reasoningEffort { body["reasoning_effort"] = .string(reasoningEffort) }
        if !baseUrl.isEmpty { body["base_url"] = .string(baseUrl) }
        return try await post("/api/model/set", body: body)
    }

    /// `GET /api/model/options` with the unconfigured providers included, so
    /// the billing screen can show every plan the account can reach.
    /// Desktop: `api/models.ts` → `getGlobalModelOptions`.
    func modelOptionsIncludingUnconfigured() async throws -> [SettingsModelProvider] {
        struct Response: Decodable { var providers: [SettingsModelProvider]? }
        let response: Response = try await get(
            "/api/model/options",
            query: [URLQueryItem(name: "include_unconfigured", value: "1")]
        )
        return response.providers ?? []
    }

    // MARK: - Delegation

    /// `GET /api/delegation/routing` — the backends, the model map and the
    /// profile routes. Desktop: `api/delegation.ts` → `getDelegationRouting`.
    func delegationRouting() async throws -> DelegationRouting {
        try await get("/api/delegation/routing")
    }

    /// `PUT /api/delegation/backend` — choose the backend subagents run on.
    /// Desktop: `api/delegation.ts` → `selectDelegationBackend`.
    func selectDelegationBackend(name: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var backend: String? }
        let response: Ok = try await put("/api/delegation/backend", body: ["backend": .string(name)])
        _ = response
    }

    /// `PUT /api/delegation/backends/model_map` — replace the model routes.
    /// Desktop: `api/delegation.ts` → `saveDelegationModelMap`.
    func saveDelegationModelMap(
        options: [DelegationRouting.ModelRoute],
        defaultRoute: String?
    ) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let body: [String: HermesValue] = [
            "options": .array(options.map { $0.wireBody }),
            "default": defaultRoute.map { HermesValue.string($0) } ?? .null,
        ]
        let response: Ok = try await put("/api/delegation/backends/model_map", body: body)
        _ = response
    }

    /// `PUT /api/delegation/backends/profile_routes` — replace the profile
    /// routes. Desktop: `api/delegation.ts` → `saveDelegationProfileRoutes`.
    func saveDelegationProfileRoutes(
        profiles: [DelegationRouting.ProfileRoute],
        defaultRoute: String?
    ) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let body: [String: HermesValue] = [
            "profiles": .array(profiles.map { $0.wireBody }),
            "default": defaultRoute.map { HermesValue.string($0) } ?? .null,
        ]
        let response: Ok = try await put("/api/delegation/backends/profile_routes", body: body)
        _ = response
    }

    // MARK: - Memory

    /// `GET /api/memory` — the active provider, the provider inventory and the
    /// built-in file counts. Desktop: `api/system.ts` → `getMemoryStatus`.
    func memoryProviderStatus() async throws -> SettingsMemoryStatus {
        try await get("/api/memory")
    }

    /// `PUT /api/memory/provider` — choose the memory provider.
    func setMemoryProvider(name: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var active: String? }
        let response: Ok = try await put("/api/memory/provider", body: ["provider": .string(name)])
        _ = response
    }

    /// `POST /api/memory/reset` — erase the built-in memory files.
    /// Desktop: `api/system.ts` → `resetMemory`.
    func resetMemory(target: String) async throws -> [String] {
        struct Response: Decodable { var ok: Bool?; var deleted: [String]? }
        let response: Response = try await post("/api/memory/reset", body: ["target": .string(target)])
        return response.deleted ?? []
    }

    /// `GET /api/memory/providers/{provider}/config?surface=declared` — the
    /// field descriptors an external memory backend publishes.
    /// Desktop: `api/system.ts` → `getMemoryProviderConfig`.
    func memoryProviderConfig(provider: String) async throws -> SettingsMemoryProviderConfig {
        try await get(
            "/api/memory/providers/\(provider.pathEscaped)/config",
            query: [URLQueryItem(name: "surface", value: "declared")]
        )
    }

    /// `PUT /api/memory/providers/{provider}/config?surface=declared`.
    /// Desktop: `api/system.ts` → `saveMemoryProviderConfig`.
    func saveMemoryProviderConfig(provider: String, values: [String: String]) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let body: [String: HermesValue] = [
            "values": .object(values.mapValues { HermesValue.string($0) })
        ]
        let response: Ok = try await put(
            "/api/memory/providers/\(provider.pathEscaped)/config",
            body: body,
            query: [URLQueryItem(name: "surface", value: "declared")]
        )
        _ = response
    }

    // MARK: - Curator

    /// `PUT /api/curator/paused` — pause or resume the memory curator.
    /// Desktop: `api/system.ts` → `setCuratorPaused`.
    func setCuratorPaused(_ paused: Bool) async throws {
        struct Ok: Decodable { var ok: Bool?; var paused: Bool? }
        let response: Ok = try await put("/api/curator/paused", body: ["paused": .bool(paused)])
        _ = response
    }

    /// `POST /api/curator/run` — run the curator now.
    /// Desktop: `api/system.ts` → `runCurator`.
    func runCurator() async throws -> SettingsActionResponse {
        try await post("/api/curator/run")
    }

    // MARK: - Terminal backends

    /// `GET /api/tools/terminal/backends` — where the agent's shell runs.
    func terminalBackends() async throws -> SettingsTerminalBackends {
        try await get("/api/tools/terminal/backends")
    }

    /// `PUT /api/tools/terminal/backend` — choose that backend.
    func selectTerminalBackend(name: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var backend: String? }
        let response: Ok = try await put("/api/tools/terminal/backend", body: ["backend": .string(name)])
        _ = response
    }

    // MARK: - Maintenance

    /// `GET /api/hermes/update/check` — the gateway's own update state.
    /// Desktop: `api/system.ts` → `checkHermesUpdate`.
    func backendUpdateCheck(force: Bool = false) async throws -> HermesUpdateCheck {
        var query: [URLQueryItem] = []
        if force { query.append(URLQueryItem(name: "force", value: "true")) }
        return try await get("/api/hermes/update/check", query: query)
    }

    /// `POST /api/hermes/update` — apply the update.
    /// Desktop: `api/system.ts` → `updateHermes`.
    func applyHermesUpdate() async throws -> SettingsActionResponse {
        try await post("/api/hermes/update")
    }

    /// `GET /api/actions/{name}/status` — tail a maintenance action's log.
    /// Desktop: `api/system.ts` → `getActionStatus`.
    func actionLogStatus(name: String, lines: Int = 200) async throws -> SettingsActionStatus {
        try await get(
            "/api/actions/\(name.pathEscaped)/status",
            query: [URLQueryItem(name: "lines", value: String(max(1, lines)))]
        )
    }

    /// `POST /api/ops/doctor` — the gateway's own health check.
    /// Desktop: `api/system.ts` → `runDoctor`.
    func runSettingsDoctor() async throws -> SettingsActionResponse {
        try await post("/api/ops/doctor")
    }

    /// `POST /api/ops/security-audit`.
    /// Desktop: `api/system.ts` → `runSecurityAudit`.
    func runSettingsSecurityAudit() async throws -> SettingsActionResponse {
        try await post("/api/ops/security-audit")
    }

    /// `POST /api/ops/backup` — archive the gateway's state.
    /// Desktop: `api/system.ts` → `runBackup`.
    func runSettingsBackup() async throws -> SettingsActionResponse {
        try await post("/api/ops/backup")
    }

    // MARK: - Web access

    /// `POST /api/webapp-access/start` — turn the served web app on.
    /// Desktop: `api/webapp-access.ts` → `startWebAccess`.
    func startWebAccess(mode: String = "lan", publicUrl: String? = nil) async throws -> WebAccessChange {
        var body: [String: HermesValue] = ["mode": .string(mode)]
        if let publicUrl { body["public_url"] = .string(publicUrl) }
        return try await post("/api/webapp-access/start", body: body)
    }

    /// `POST /api/webapp-access/stop` — turn it off.
    /// Desktop: `api/webapp-access.ts` → `stopWebAccess`.
    func stopWebAccess() async throws -> WebAccessChange {
        try await post("/api/webapp-access/stop")
    }

    /// `GET /api/webapp-access/status` — the state of the served web app.
    /// Desktop: `api/webapp-access.ts` → `getWebAccessStatus`.
    func webAccessState() async throws -> WebAccessChange {
        try await get("/api/webapp-access/status")
    }

    /// `POST /api/webapp-access/restart` — restart the gateway onto the
    /// saved Web Access config, and nothing else.
    /// Desktop: `api/webapp-access.ts` → `restartWebAccess`.
    func restartWebAccess() async throws -> WebAccessChange {
        try await post("/api/webapp-access/restart")
    }

    // MARK: - Desktop plugins

    /// `GET /api/desktop-plugins/root` — the folder the gateway hosts the
    /// desktop plugins in.
    func desktopPluginsRoot() async throws -> String {
        struct Response: Decodable { var root: String? }
        let response: Response = try await get("/api/desktop-plugins/root")
        return response.root ?? ""
    }

    /// `GET /api/desktop-plugins/list` — the plugin folders under that root.
    func desktopPlugins(path: String) async throws -> [SettingsDesktopPluginEntries.Entry] {
        let response: SettingsDesktopPluginEntries = try await get(
            "/api/desktop-plugins/list",
            query: [URLQueryItem(name: "path", value: path)]
        )
        return response.entries ?? []
    }
}

// MARK: - Wire bodies

extension SettingsCustomEndpointUpdate {
    /// The body the gateway's model expects, with the keys the client sends
    /// under their wire names.
    var wireBody: [String: HermesValue] {
        var body: [String: HermesValue] = [
            "name": .string(name),
            "base_url": .string(baseUrl),
            "model": .string(model),
        ]
        if let id { body["id"] = .string(id) }
        if let apiKey, !apiKey.isEmpty { body["api_key"] = .string(apiKey) }
        if let apiMode { body["api_mode"] = .string(apiMode) }
        if let models { body["models"] = .array(models.map { HermesValue.string($0) }) }
        if let makeDefault { body["make_default"] = .bool(makeDefault) }
        return body
    }
}

extension DelegationRouting.ModelRoute {
    /// The route as the gateway stores it.
    var wireBody: HermesValue {
        var fields: [String: HermesValue] = [:]
        for (key, value) in extra ?? [:] {
            fields[key] = HermesValue(flexible: value)
        }
        fields["name"] = .string(name)
        if let description { fields["description"] = .string(description) }
        if let model { fields["model"] = .string(model) }
        if let provider { fields["provider"] = .string(provider) }
        if let baseUrl { fields["base_url"] = .string(baseUrl) }
        if let reasoningEffort { fields["reasoning_effort"] = .string(reasoningEffort) }
        if let serviceTier { fields["service_tier"] = .string(serviceTier) }
        if let fallbackProviders {
            fields["fallback_providers"] = .array(fallbackProviders.map { HermesValue.string($0) })
        }
        if let apiKey { fields["api_key"] = .string(apiKey) }
        return .object(fields)
    }
}

extension DelegationRouting.ProfileRoute {
    /// The profile route as the gateway stores it.
    var wireBody: HermesValue {
        var fields: [String: HermesValue] = ["name": .string(name)]
        if let description { fields["description"] = .string(description) }
        return .object(fields)
    }
}
