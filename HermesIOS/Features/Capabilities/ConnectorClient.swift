import Foundation

// MARK: - REST twins
//
// The connectors and plugins screens reach the gateway over its JSON-RPC
// socket, but the MCP server list and the skill hub are plain REST. These are
// the endpoints the desktop's `src/api/mcp.ts` and the skills hub router
// expose.

extension HermesClient {

    // MARK: MCP servers

    /// The structured server list: the config's servers plus the ones the
    /// installed plugins brought.
    func connectorMCPServers() async throws -> [ConnectorMCPServer] {
        struct Response: Decodable { var servers: [ConnectorMCPServer]? }
        let response: Response = try await get("/api/mcp/servers")
        return response.servers ?? []
    }

    /// Take one server off this machine.
    func removeConnectorMCPServer(name: String) async throws {
        struct Response: Decodable { var ok: Bool? }
        let response: Response = try await delete("/api/mcp/servers/\(name.pathEscaped)")
        _ = response
    }

    /// Add a server to this machine.
    func addConnectorMCPServer(
        name: String,
        url: String?,
        command: String?,
        args: [String],
        auth: String?
    ) async throws {
        struct Response: Decodable { var ok: Bool?; var name: String? }
        var body: [String: HermesValue] = [
            "name": .string(name),
            "args": .array(args.map { .string($0) }),
        ]
        if let url { body["url"] = .string(url) }
        if let command { body["command"] = .string(command) }
        if let auth { body["auth"] = .string(auth) }
        let response: Response = try await post("/api/mcp/servers", body: body)
        _ = response
    }

    /// Switch one server on or off. The change lands on the next session.
    func setConnectorMCPServerEnabled(name: String, enabled: Bool) async throws {
        struct Response: Decodable { var ok: Bool?; var name: String?; var enabled: Bool? }
        let response: Response = try await put(
            "/api/mcp/servers/\(name.pathEscaped)/enabled",
            body: ["enabled": .bool(enabled)]
        )
        _ = response
    }

    /// Persist the per-server tool filter.
    func setConnectorMCPServerTools(
        name: String,
        include: [String]?,
        exclude: [String]?
    ) async throws {
        struct Response: Decodable { var ok: Bool?; var name: String? }
        var body: [String: HermesValue] = [:]
        if let include { body["include"] = .array(include.map { .string($0) }) }
        if let exclude { body["exclude"] = .array(exclude.map { .string($0) }) }
        let response: Response = try await put(
            "/api/mcp/servers/\(name.pathEscaped)/tools",
            body: body
        )
        _ = response
    }

    /// Connect to the server, list its tools and disconnect again.
    func testConnectorMCPServer(name: String, refresh: Bool = false) async throws -> MCPTestResult {
        var query: [URLQueryItem] = []
        if refresh { query.append(URLQueryItem(name: "refresh", value: "true")) }
        return try await post(
            "/api/mcp/servers/\(name.pathEscaped)/test",
            query: query,
            as: MCPTestResult.self
        )
    }

    /// Start an MCP OAuth flow and hand back the consent page's address.
    func startConnectorMCPOAuth(name: String) async throws -> MCPOAuthFlowResult {
        try await post("/api/mcp/servers/\(name.pathEscaped)/auth", as: MCPOAuthFlowResult.self)
    }

    /// Read one MCP OAuth flow's state.
    func connectorMCPOAuthFlow(flowId: String) async throws -> MCPOAuthFlowResult {
        try await get("/api/mcp/oauth/flows/\(flowId.pathEscaped)", as: MCPOAuthFlowResult.self)
    }

    // MARK: Skills hub

    /// Install one hub skill. The gateway spawns the install in the background
    /// and answers with the action's name.
    func installSkillHub(identifier: String) async throws -> String? {
        struct Response: Decodable { var ok: Bool?; var name: String?; var pid: Int? }
        let response: Response = try await post(
            "/api/skills/hub/install",
            body: ["identifier": .string(identifier)]
        )
        return response.name
    }

    /// Remove one hub skill.
    func uninstallSkillHub(name: String) async throws {
        struct Response: Decodable { var ok: Bool?; var name: String? }
        let response: Response = try await post(
            "/api/skills/hub/uninstall",
            body: ["name": .string(name)]
        )
        _ = response
    }

    /// Update every installed hub skill.
    func updateSkillHub() async throws -> String? {
        struct Response: Decodable { var ok: Bool?; var name: String?; var pid: Int? }
        let response: Response = try await post("/api/skills/hub/update")
        return response.name
    }

    /// The hub skills that have a newer upstream version.
    func skillHubUpdates() async throws -> [SkillHubUpdate] {
        struct Response: Decodable { var updates: [SkillHubUpdate]? }
        let response: Response = try await get("/api/skills/hub/updates")
        return response.updates ?? []
    }

    // MARK: Background actions

    /// Tail a background action the gateway spawned (a skill install, an
    /// update run).
    func connectorActionStatus(name: String, lines: Int = 120) async throws -> ConnectorActionStatus {
        try await get(
            "/api/actions/\(name.pathEscaped)/status",
            query: [URLQueryItem(name: "lines", value: String(lines))],
            as: ConnectorActionStatus.self
        )
    }
}

// MARK: - Skill hub transport

/// The hub's own REST door.
///
/// The shared client waits 30 seconds for the first byte of an answer, but a
/// hub search fans out across every configured source and the gateway's own
/// budget for that is 30 seconds — the answer often lands after the shared
/// client's timeout. The hub therefore gets its own session: 45 seconds like
/// the desktop, and 120 for the update sweep that walks every source.
actor SkillHubREST {
    static let shared = SkillHubREST()

    private let session: URLSession
    private let slowSession: URLSession
    private var baseURL: URL?
    private var apiKey: String?
    private var profile: String?

    init() {
        self.session = Self.makeSession(requestTimeout: 45)
        self.slowSession = Self.makeSession(requestTimeout: 120)
    }

    private static func makeSession(requestTimeout: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = 300
        // A wrong address must fail fast rather than park the request.
        config.waitsForConnectivity = false
        // The gateway's JSON answers carry no cache headers, so URLSession
        // would cache them heuristically — a live hub must never be served
        // from disk.
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        return URLSession(configuration: config)
    }

    func configure(baseURL: URL?, apiKey: String?, profile: String? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.profile = profile
    }

    // MARK: Reads

    /// The connected sources, the featured skills and what is installed.
    func sources() async throws -> SkillHubSourcesResponse {
        try await get("/api/skills/hub/sources", as: SkillHubSourcesResponse.self)
    }

    /// Search every source at once.
    func search(
        query: String,
        source: String = "all",
        limit: Int = 20
    ) async throws -> SkillHubSearchResponse {
        try await get(
            "/api/skills/hub/search",
            query: [
                URLQueryItem(name: "q", value: query),
                URLQueryItem(name: "source", value: source),
                URLQueryItem(name: "limit", value: String(limit)),
            ],
            as: SkillHubSearchResponse.self
        )
    }

    /// A skill's SKILL.md and file manifest, read without installing it.
    func preview(identifier: String) async throws -> SkillHubPreview {
        try await get(
            "/api/skills/hub/preview",
            query: [URLQueryItem(name: "identifier", value: identifier)],
            as: SkillHubPreview.self
        )
    }

    /// The install-time security scan, without installing it.
    func scan(identifier: String) async throws -> SkillHubScanResult {
        try await get(
            "/api/skills/hub/scan",
            query: [URLQueryItem(name: "identifier", value: identifier)],
            as: SkillHubScanResult.self
        )
    }

    /// The optional skills that ship with Hermes but install on demand.
    func official() async throws -> [OfficialSkillInfo] {
        struct Response: Decodable { var skills: [OfficialSkillInfo]? }
        let response: Response = try await get("/api/skills/hub/official", as: Response.self)
        return response.skills ?? []
    }

    /// The skills with a newer upstream version. Slow: it walks every source.
    func updates() async throws -> [SkillHubUpdate] {
        struct Response: Decodable { var updates: [SkillHubUpdate]? }
        let response: Response = try await slowGet("/api/skills/hub/updates", as: Response.self)
        return response.updates ?? []
    }

    // MARK: Plumbing

    private func get<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: T.Type
    ) async throws -> T {
        let data = try await perform(path: path, query: query, session: session)
        do {
            return try HermesCoding.decoder.decode(T.self, from: data)
        } catch {
            throw HermesError.decoding(String(describing: error))
        }
    }

    private func slowGet<T: Decodable>(
        _ path: String,
        query: [URLQueryItem] = [],
        as type: T.Type
    ) async throws -> T {
        let data = try await perform(path: path, query: query, session: slowSession)
        do {
            return try HermesCoding.decoder.decode(T.self, from: data)
        } catch {
            throw HermesError.decoding(String(describing: error))
        }
    }

    private func perform(
        path: String,
        query: [URLQueryItem],
        session: URLSession
    ) async throws -> Data {
        guard let baseURL else { throw HermesError.notConfigured }
        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw HermesError.transport("無效的伺服器網址")
        }

        var items = query
        if let profile, !profile.isEmpty, !items.contains(where: { $0.name == "profile" }) {
            items.append(URLQueryItem(name: "profile", value: profile))
        }
        components.queryItems = items.isEmpty ? nil : items

        guard let url = components.url else { throw HermesError.transport("無法建立請求網址") }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        await applyAuth(to: &request)

        do {
            let (data, response) = try await session.data(for: request)
            try validate(response, data: data)
            return data
        } catch let error as HermesError {
            throw error
        } catch let error as URLError {
            switch error.code {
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

    /// The credential to send, read fresh every time — the same rule the
    /// shared client follows: a signed-in session's bearer first, the
    /// deployment token otherwise.
    private func applyAuth(to request: inout URLRequest) async {
        if let bearer = await HermesCredential.shared.current(), !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            return
        }
        guard let apiKey, !apiKey.isEmpty else { return }
        request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.transport("無效的回應")
        }
        if http.statusCode == 401 {
            throw HermesError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw HermesError.server(status: http.statusCode, body: body)
        }
    }
}

// MARK: - Payloads

struct ConnectorMCPServersResponse: Decodable {
    var servers: [ConnectorMCPServer]?
}

struct ConnectorActionStatus: Decodable {
    var name: String?
    var running: Bool?
    var exitCode: Int?
    var lines: [String]?
}

struct SkillHubUpdate: Decodable, Identifiable, Hashable {
    var name: String?
    var identifier: String?
    var source: String?

    var id: String { identifier ?? name ?? UUID().uuidString }
}
