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
