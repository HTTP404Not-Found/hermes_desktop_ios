import Foundation

// MARK: - Errors

/// The gateway's own "this route does not exist here" answer.
///
/// A 404 is the documented answer for a route the serving surface leaves out
/// (`SurfacePolicy` in `web_server_surface.py`): `/api/webapp-access/*` and
/// `/api/desktop-plugins/*` only exist where the gateway serves a browser or
/// the native app. It is not a failure the user can act on, so callers treat
/// it as "not available here" instead of an error.
extension HermesError {
    static func isMissingFeature(_ error: Error) -> Bool {
        guard case .server(let status, _)? = error as? HermesError else { return false }
        return status == 404
    }
}

enum HermesError: LocalizedError, Equatable {
    case notConfigured
    case unreachable(String)
    case unauthorized
    case server(status: Int, body: String)
    case decoding(String)
    case transport(String)
    case missingCapability(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "尚未設定 Hermes 伺服器連線。"
        case .unreachable(let host):
            return "無法連線到 \(host)。請確認伺服器已啟動，並且 iPhone 與它在同一個網路。"
        case .unauthorized:
            return "這個伺服器要求登入，或目前的工作階段已過期。"
        case .server(let status, let body):
            let detail = body.isEmpty ? "" : " — \(body.prefix(200))"
            return "伺服器回應錯誤（HTTP \(status)）\(detail)"
        case .decoding(let detail):
            return "無法解析伺服器回應：\(detail)"
        case .transport(let detail):
            return "網路錯誤：\(detail)"
        case .missingCapability(let what):
            return "這個後端版本不支援\(what)。"
        }
    }
}

// MARK: - Client

/// The gated middleware's 401 body, read the same way the desktop's own SPA
/// reads it: only `unauthenticated` / `session_expired` mean the session is
/// gone. Both are the codes `/api/*` refusals carry, next to a `login_url`.
enum HermesGateResponse {
    static func namesSessionRefusal(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = object["error"] as? String
        else { return false }
        return error == "session_expired" || error == "unauthenticated"
    }
}

/// The session for the requests that do not go through `HermesClient`.
///
/// They talk to the same gateway, so they share its one rule: a live answer
/// is never served from the disk. `URLSession.shared` caches heuristically
/// when the gateway sends no cache headers, and a stale `/api/status` kept
/// saying "this deployment needs a sign-in" after the user had signed in.
enum HermesUncachedSession {
    static let shared: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()
}

/// The Hermes gateway HTTP API.
///
/// Paths mirror the desktop's own client one-for-one; the base URL is the
/// gateway origin (for a phone, the `lan_address` the gateway reports through
/// `GET /api/webapp-access/status`). Every scoped call carries `?profile=`,
/// the same way the desktop does.
actor HermesClient {
    private let session: URLSession
    private var baseURL: URL?
    private var apiKey: String?
    private var bearerToken: String?
    /// The last transport error, so a caller that swallowed it with `try?` can
    /// still tell an empty answer from a refused one.
    private(set) var lastError: Error?
    /// What the gateway answered on the last 401, kept so the settings screen
    /// can show a reason instead of a bare "unauthorized".
    private(set) var lastRefusalDetail: String?
    private var profile: String?

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        // Waiting for connectivity turns a wrong address into an endless
        // spinner: the request is parked until the network "changes" instead of
        // failing. The connect screen needs the failure to say what is wrong.
        config.waitsForConnectivity = false
        // The gateway's JSON answers carry no cache headers, so URLSession
        // caches them heuristically — and a cached `/api/status` kept saying
        // "this deployment needs a sign-in" after the user had signed in.
        // The desktop's client never caches (Node's fetch has no cache), and a
        // live gateway's state must never be served from disk either.
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        self.session = URLSession(configuration: config)
    }

    func configure(baseURL: URL?, apiKey: String?, profile: String? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.profile = profile
    }

    /// Use a signed-in bearer instead of a deployment token. A gated gateway
    /// (one exposed on the network) rejects the deployment token entirely.
    func setBearerToken(_ token: String?) {
        self.bearerToken = token
    }

    /// Point the requests at a profile.
    ///
    /// The profile is a global switch (the desktop's profile switcher moves
    /// the whole sidebar), so it also goes into the shared slot every client
    /// reads: a screen that built its own client would otherwise keep
    /// reading the previous profile after the switch.
    func setProfile(_ profile: String?) async {
        self.profile = profile
        await HermesProfile.shared.set(profile)
    }

    var isConfigured: Bool { baseURL != nil }

    // MARK: Low-level

    func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await perform(method: "GET", path: path, query: query, body: nil)
        return try decode(data)
    }

    func post<T: Decodable>(
        _ path: String,
        body: [String: HermesValue]? = nil,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await perform(method: "POST", path: path, query: query, body: body)
        return try decode(data)
    }

    func put<T: Decodable>(
        _ path: String,
        body: [String: HermesValue]? = nil,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await perform(method: "PUT", path: path, query: query, body: body)
        return try decode(data)
    }

    func patch<T: Decodable>(
        _ path: String,
        body: [String: HermesValue]? = nil,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await perform(method: "PATCH", path: path, query: query, body: body)
        return try decode(data)
    }

    func delete<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: T.Type = T.self
    ) async throws -> T {
        let data = try await perform(method: "DELETE", path: path, query: query, body: nil)
        return try decode(data)
    }

    func postRaw(_ path: String, body: Data?, contentType: String) async throws -> Data {
        guard let baseURL else { throw HermesError.notConfigured }
        // The profile rides on the query string the same way it rides on
        // every REST call (`?profile=`), so a request that names its own
        // body keeps working under a switched profile. The audio endpoints
        // take it (`web_routers/audio.py`, "profile: Optional[str] = None")
        // and the desktop's own `speakText` sends it too
        // (`apps/desktop/src/api/system.ts`).
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { throw HermesError.transport("無效的伺服器網址") }
        if let profile = await profileName(), !profile.isEmpty {
            components.queryItems = [URLQueryItem(name: "profile", value: profile)]
        }
        guard let url = components.url else { throw HermesError.transport("無法建立請求網址") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response, data: data)
        return data
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try HermesCoding.decoder.decode(T.self, from: data)
        } catch {
            throw HermesError.decoding(String(describing: error))
        }
    }

    private func perform(
        method: String,
        path: String,
        query: [URLQueryItem],
        body: [String: HermesValue]?
    ) async throws -> Data {
        guard let baseURL else { throw HermesError.notConfigured }
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else { throw HermesError.transport("無效的伺服器網址") }

        var items = query
        if let profile = await profileName(), !profile.isEmpty,
           !items.contains(where: { $0.name == "profile" }) {
            items.append(URLQueryItem(name: "profile", value: profile))
        }
        components.queryItems = items.isEmpty ? nil : items

        guard let url = components.url else { throw HermesError.transport("無法建立請求網址") }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        await applyAuth(to: &request)

        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try HermesCoding.encoder.encode(body)
        }

        do {
            let (data, response) = try await session.data(for: request)
            try validate(response, data: data)
            return data
        } catch let error as HermesError {
            lastError = error
            throw error
        } catch let error as URLError {
            lastError = error
            switch error.code {
            case .appTransportSecurityRequiresSecureConnection:
                throw HermesError.transport("這個伺服器要求 HTTPS。請在位址前面加上 https://，或直接填網域名稱讓 App 自動選用 HTTPS。")
            case .cannotFindHost, .cannotConnectToHost, .notConnectedToInternet,
                 .networkConnectionLost, .timedOut:
                throw HermesError.unreachable(baseURL.host ?? baseURL.absoluteString)
            default:
                throw HermesError.transport(error.localizedDescription)
            }
        } catch {
            throw HermesError.transport(error.localizedDescription)
        }
    }

    /// The credential to send, read fresh every time.
    ///
    /// A signed-in deployment issues no API key, so the session bearer is the
    /// only credential there is — and the tab screens that build their own
    /// client (skills, toolsets, MCP, settings, files) used to carry none of
    /// it, so every one of those calls came back 401 while the screens sharing
    /// `HermesStore.client` worked. Reading the shared credential per request
    /// also covers the ordering: a screen's client is configured before the
    /// sign-in completes, so a value captured at configure time would be empty.
    private func credential() async -> String? {
        // The shared slot is what every screen reads, so a session renewed
        // anywhere reaches all of them; this client's own value is the
        // fallback for a client that was pointed at a session directly.
        if let shared = await HermesCredential.shared.current() { return shared }
        return bearerToken
    }

    /// The profile this request is scoped to.
    ///
    /// The shared slot is what every screen reads, so a profile switched in
    /// one place reaches all of them; this client's own value is the
    /// fallback for a client that was pointed at a profile directly.
    private func profileName() async -> String? {
        if let shared = await HermesProfile.shared.current() { return shared }
        return profile
    }

    private func applyAuth(to request: inout URLRequest) async {
        // Either/or, never both: the gate checks a presented bearer first and
        // never falls back to the session-token header (`middleware.py`,
        // "The gate consults it only when no bearer was sent"). Sending the
        // deployment token in both places made every scoped call answer a bare
        // 401 even though the header alone works — which is why 技能 / 工具集 /
        // MCP came back Unauthorized. The desktop's own transport does the same
        // thing: `options.bearer ? Authorization : X-Hermes-Session-Token`.
        if let bearer = await credential(), !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            return
        }
        guard let apiKey, !apiKey.isEmpty else { return }
        request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        lastError = nil
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.transport("無效的回應")
        }
        if http.statusCode == 401 {
            // The gate answers every refusal with the same envelope, so the body
            // is what tells a dead session from one endpoint saying "not you".
            let body = String(data: data, encoding: .utf8) ?? ""
            lastRefusalDetail = body
            if HermesGateResponse.namesSessionRefusal(data) {
                throw HermesError.unauthorized
            }
            // The desktop's own client only treats those codes as a session
            // problem; a domain-level 401 stays an ordinary error so callers
            // (and the user) see which endpoint refused.
            throw HermesError.server(status: 401, body: body)
        }
        guard (200..<300).contains(http.statusCode) else {
            // 403 is a permission refusal, not a dead session: the credential
            // is fine and must not be thrown away because one endpoint is out
            // of reach for this account.
            let body = String(data: data, encoding: .utf8) ?? ""
            throw HermesError.server(status: http.statusCode, body: body)
        }
    }

    // MARK: - Status & connection

    func status() async throws -> StatusResponse {
        try await get("/api/status")
    }

    /// The gateway's LAN address — what a phone should dial.
    func webAccessStatus() async throws -> WebAccessStatus {
        try await get("/api/webapp-access/status")
    }

    // MARK: - Sessions

    func sessions(
        limit: Int = 40,
        offset: Int = 0,
        minMessages: Int = 0,
        archived: String = "exclude",
        order: String = "recent"
    ) async throws -> PaginatedSessions {
        try await get(
            "/api/sessions",
            query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "offset", value: String(offset)),
                URLQueryItem(name: "min_messages", value: String(minMessages)),
                URLQueryItem(name: "archived", value: archived),
                URLQueryItem(name: "order", value: order),
            ]
        )
    }

    /// One request for the three sidebar slices the desktop batches.
    func sidebarSessions(
        recentsProfile: String,
        recentsLimit: Int = 20,
        cronLimit: Int = 10,
        messagingLimit: Int = 10
    ) async throws -> SidebarSessionsResponse {
        try await get(
            "/api/profiles/sessions/sidebar",
            query: [
                URLQueryItem(name: "recents_profile", value: recentsProfile),
                URLQueryItem(name: "recents_limit", value: String(recentsLimit)),
                URLQueryItem(name: "cron_limit", value: String(cronLimit)),
                URLQueryItem(name: "messaging_limit", value: String(messagingLimit)),
            ]
        )
    }

    func session(id: String) async throws -> SessionInfo {
        try await get("/api/sessions/\(id.pathEscaped)")
    }

    func sessionMessages(
        id: String,
        limit: Int = 100,
        offset: Int = 0,
        order: String = "oldest",
        beforeCursor: String? = nil
    ) async throws -> SessionMessagesResponse {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let beforeCursor, !beforeCursor.isEmpty {
            // The cursor read drops offset and order, the way the desktop's
            // wrapper sends it (apps/desktop/src/api/sessions.ts): the
            // gateway refuses offset > 0 or order = oldest alongside a
            // cursor (web_routers/sessions.py _parse_before_cursor).
            query.append(URLQueryItem(name: "before_cursor", value: beforeCursor))
        } else {
            query.append(URLQueryItem(name: "offset", value: String(offset)))
            query.append(URLQueryItem(name: "order", value: order))
        }
        return try await get("/api/sessions/\(id.pathEscaped)/messages", query: query)
    }

    func searchSessions(query: String) async throws -> [SessionSearchResult] {
        struct Response: Decodable { var results: [SessionSearchResult]? }
        let response: Response = try await get(
            "/api/sessions/search",
            query: [URLQueryItem(name: "q", value: query)]
        )
        return response.results ?? []
    }

    /// The fenced write.
    ///
    /// The desktop reads the session's mutation snapshot first and carries
    /// that precondition into the write
    /// (apps/shared/src/session-http-mutations.ts), because the gateway
    /// refuses an unfenced write outright — 409 `mutation_identity_required`
    /// (`hermes_cli/web_server_sessions.py`). Without the identity, a
    /// rename, pin, archive, read-mark or delete fails on a current gateway.
    func mutateSession(id: String, body: [String: HermesValue]) async throws {
        struct Ok: Decodable { var ok: Bool? }
        var payload = body
        if let identity = try await mutationIdentity(id: id) {
            payload.merge(identity) { _, new in new }
        }
        let response: Ok = try await patch("/api/sessions/\(id.pathEscaped)", body: payload)
        _ = response
    }

    /// The same write, with the identity in the query: the gateway reads a
    /// delete's precondition from the URL, not from a body.
    func deleteSession(id: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        var query: [URLQueryItem] = []
        if let identity = try await mutationIdentity(id: id) {
            for (name, value) in identity {
                query.append(URLQueryItem(name: name, value: Self.queryValue(value)))
            }
        }
        let response: Ok = try await delete("/api/sessions/\(id.pathEscaped)", query: query)
        _ = response
    }

    /// `GET /api/sessions/{id}/mutation-snapshot` — the precondition a write
    /// carries.
    func sessionMutationSnapshot(id: String) async throws -> SessionMutationSnapshot {
        try await get("/api/sessions/\(id.pathEscaped)/mutation-snapshot")
    }

    /// The identity a write carries: a fresh request id and the revision the
    /// snapshot read.
    ///
    /// `nil` means the gateway has no snapshot route at all — an older
    /// backend that takes a plain write. A snapshot that exists but names no
    /// session is an error, not a licence to write blind.
    private func mutationIdentity(id: String) async throws -> [String: HermesValue]? {
        let snapshot: SessionMutationSnapshot
        do {
            snapshot = try await sessionMutationSnapshot(id: id)
        } catch {
            // An older gateway answers the missing route with its own
            // "not found" or with the dashboard's HTML. Both mean the route
            // is absent, and such a gateway accepts a plain write — the
            // desktop degrades to one on the same signal
            // (apps/desktop/src/api/sessions.ts, `mutateSessionFenced`).
            guard Self.isUnroutedSessionPath(error) else { throw error }
            return nil
        }
        guard snapshot.exists == true else {
            throw HermesError.missingCapability("這個對話的變更快照")
        }
        var identity: [String: HermesValue] = [
            "request_id": .string(UUID().uuidString.lowercased()),
            "expected_revision": .number(Double(snapshot.runtimeRevision ?? 0)),
        ]
        if let generation = snapshot.runtimeGeneration {
            identity["expected_generation"] = .number(Double(generation))
        }
        return identity
    }

    /// A body value as the string a query parameter carries.
    private static func queryValue(_ value: HermesValue) -> String {
        switch value {
        case .string(let text): return text
        case .number(let number): return number == number.rounded() ? String(Int(number)) : String(number)
        case .bool(let flag): return String(flag)
        default: return ""
        }
    }

    /// Whether a failed call proves the ROUTE is absent, rather than that the
    /// call itself failed.
    ///
    /// The desktop's rule for routes with a path parameter
    /// (apps/desktop/src/lib/gateway-rpc.ts, `isUnroutedRestPath`) only
    /// trusts the backend's catch-all verdict, because a handler's own 404 —
    /// an unknown session — never means the route is gone. A phone also has
    /// to keep working against an older gateway, which takes a plain write,
    /// so any 404 and the dashboard's HTML both count here.
    static func isUnroutedSessionPath(_ error: Error) -> Bool {
        guard let hermesError = error as? HermesError else { return false }
        switch hermesError {
        case .decoding:
            // The dashboard's HTML where the API should be.
            return true
        case .server(let status, _):
            return status == 404
        default:
            return false
        }
    }

    // MARK: - Models

    func modelInfo() async throws -> ModelInfoResponse {
        try await get("/api/model/info")
    }

    func modelOptions() async throws -> ModelOptionsResult {
        try await get("/api/model/options")
    }

    /// Assign a model to a slot.
    ///
    /// `scope` is required by the gateway (`ModelAssignment.scope`) and must
    /// be `"main"` or `"auxiliary"`; without it every call is refused with a
    /// 422 and the model picker never takes effect. An auxiliary assignment
    /// also names the `task` it belongs to.
    func setModel(provider: String, model: String, scope: String = "main", task: String = "") async throws {
        struct Ok: Decodable { var ok: Bool? }
        var body: [String: HermesValue] = [
            "scope": .string(scope),
            "provider": .string(provider),
            "model": .string(model),
        ]
        if !task.isEmpty { body["task"] = .string(task) }
        let response: Ok = try await post("/api/model/set", body: body)
        _ = response
    }

    // MARK: - Capabilities

    func skills() async throws -> [SkillInfo] {
        try await get("/api/skills")
    }

    func skillContent(name: String) async throws -> String {
        struct Content: Decodable { var content: String }
        let response: Content = try await get(
            "/api/skills/content",
            query: [URLQueryItem(name: "name", value: name)]
        )
        return response.content
    }

    func setSkillEnabled(name: String, enabled: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/skills/toggle",
            body: ["name": .string(name), "enabled": .bool(enabled)]
        )
        _ = response
    }

    func toolsets() async throws -> [ToolsetInfo] {
        try await get("/api/tools/toolsets")
    }

    func setToolsetEnabled(name: String, enabled: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/tools/toolsets/\(name.pathEscaped)",
            body: ["enabled": .bool(enabled)]
        )
        _ = response
    }

    func mcpServers() async throws -> [McpServerSummary] {
        struct Response: Decodable { var servers: [McpServerSummary]? }
        let response: Response = try await get("/api/mcp/servers")
        return response.servers ?? []
    }

    func setMcpServerEnabled(name: String, enabled: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/mcp/servers/\(name.pathEscaped)/enabled",
            body: ["enabled": .bool(enabled)]
        )
        _ = response
    }

    // MARK: - Agents (profiles)

    func profiles() async throws -> [ProfileInfo] {
        struct Response: Decodable { var profiles: [ProfileInfo]? }
        let response: Response = try await get("/api/profiles")
        return response.profiles ?? []
    }

    func profileSoul(name: String) async throws -> String {
        struct Soul: Decodable { var content: String?; var exists: Bool? }
        let response: Soul = try await get("/api/profiles/\(name.pathEscaped)/soul")
        return response.content ?? ""
    }

    func updateProfileSoul(name: String, content: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/profiles/\(name.pathEscaped)/soul",
            body: ["content": .string(content)]
        )
        _ = response
    }

    // MARK: - Automation (routines)

    func cronJobs() async throws -> [CronJob] {
        try await get("/api/cron/jobs")
    }

    func cronRuns(jobID: String, limit: Int = 20) async throws -> [SessionInfo] {
        struct Response: Decodable { var runs: [SessionInfo]? }
        let response: Response = try await get(
            "/api/cron/jobs/\(jobID.pathEscaped)/runs",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        )
        return response.runs ?? []
    }

    func cronAction(jobID: String, action: String) async throws -> CronJob {
        try await post("/api/cron/jobs/\(jobID.pathEscaped)/\(action)")
    }

    // MARK: - Messaging & webhooks

    func messagingPlatforms() async throws -> [MessagingPlatformInfo] {
        struct Response: Decodable { var platforms: [MessagingPlatformInfo]? }
        let response: Response = try await get("/api/messaging/platforms")
        return response.platforms ?? []
    }

    func webhooks() async throws -> WebhooksResponse {
        try await get("/api/webhooks")
    }

    // MARK: - Config & system

    func config() async throws -> HermesConfig {
        try await get("/api/config")
    }

    /// The gateway reads the record under a `config` key
    /// (`ConfigUpdate.config`), so a bare body is refused with a 422.
    func saveConfig(_ body: [String: HermesValue]) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put("/api/config", body: ["config": .object(body)])
        _ = response
    }

    func envVars() async throws -> [String: EnvVarInfo] {
        try await get("/api/env")
    }

    func setEnvVar(key: String, value: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put("/api/env", body: ["key": .string(key), "value": .string(value)])
        _ = response
    }

    func memoryStatus() async throws -> MemoryStatus {
        try await get("/api/memory")
    }

    func curatorStatus() async throws -> CuratorStatus {
        try await get("/api/curator")
    }

    func logs(lines: Int = 200, level: String? = nil) async throws -> LogsResponse {
        var query = [URLQueryItem(name: "lines", value: String(lines))]
        if let level { query.append(URLQueryItem(name: "level", value: level)) }
        return try await get("/api/logs", query: query)
    }

    func starmapGraph() async throws -> StarmapGraph {
        try await get("/api/learning/graph")
    }

    // MARK: - Voice

    func transcribe(audio: Data, mimeType: String = "audio/m4a") async throws -> String {
        let boundary = "hermes-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"recording.m4a\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(audio)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        let data = try await postRaw(
            "/api/audio/transcribe",
            body: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        let response = try HermesCoding.decoder.decode(AudioTranscriptionResponse.self, from: data)
        return response.transcript ?? ""
    }

    func speak(text: String) async throws -> (data: Data, mimeType: String) {
        let data = try await postRaw(
            "/api/audio/speak",
            body: try HermesCoding.encoder.encode(
                ["text": HermesValue.string(text)] as [String: HermesValue]
            ),
            contentType: "application/json"
        )
        let response = try HermesCoding.decoder.decode(AudioSpeakResponse.self, from: data)
        guard let urlString = response.dataURL else {
            throw HermesError.decoding("語音回應缺少音訊")
        }

        // The gateway answers with either an inline `data:` payload or a URL
        // the phone has to fetch; the desktop plays both through the same
        // element, so both shapes resolve to raw bytes here.
        let audio: Data
        if urlString.hasPrefix("data:") {
            let payload = urlString.removingPercentEncoding ?? urlString
            guard let comma = payload.firstIndex(of: ","),
                  let decoded = Data(base64Encoded: String(payload[payload.index(after: comma)...]))
            else { throw HermesError.decoding("語音回應的音訊格式無法解讀") }
            audio = decoded
        } else {
            guard let url = URL(string: urlString) else {
                throw HermesError.decoding("語音回應的音訊位址無效")
            }
            let (fetched, _) = try await HermesUncachedSession.shared.data(from: url)
            audio = fetched
        }
        return (audio, response.mimeType ?? "audio/mpeg")
    }
}

// MARK: - Helpers

extension String {
    var pathEscaped: String {
        addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? self
    }
}
