import Foundation

// MARK: - Skills

/// The endpoints the capabilities screens need beyond the shared client.
///
/// The paths mirror the desktop's own API client one-for-one, so a phone
/// and the desktop ask the same gateway the same questions.
extension HermesClient {

    /// Lock a skill against agent edits. The user's own edits stay allowed.
    func toggleSkillLock(name: String, locked: Bool) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await put(
            "/api/skills/lock",
            body: ["name": .string(name), "locked": .bool(locked)]
        )
        _ = response
    }

    /// The editable text of a learned skill.
    func skillLearningNode(name: String) async throws -> SkillLearningNode {
        try await get(
            "/api/learning/node",
            query: [URLQueryItem(name: "id", value: name)]
        )
    }

    /// Write a learned skill's text back.
    func writeSkillLearningNode(name: String, content: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var message: String? }
        let response: Ok = try await put(
            "/api/learning/node",
            body: ["id": .string(name), "content": .string(content)]
        )
        _ = response
    }

    // MARK: - Toolsets

    /// The provider matrix of one toolset.
    func toolsetConfig(name: String) async throws -> ToolsetConfigResponse {
        try await get("/api/tools/toolsets/\(name.pathEscaped)/config")
    }

    /// Choose the provider a toolset runs on.
    func selectToolsetProvider(name: String, provider: String, capability: String? = nil) async throws {
        struct Ok: Decodable { var ok: Bool?; var name: String? }
        var body: [String: HermesValue] = ["provider": .string(provider)]
        if let capability { body["capability"] = .string(capability) }
        let response: Ok = try await put(
            "/api/tools/toolsets/\(name.pathEscaped)/provider",
            body: body
        )
        _ = response
    }

    /// The models one toolset backend can run on.
    func toolsetModels(name: String, provider: String? = nil) async throws -> ToolsetModelsResponse {
        var query: [URLQueryItem] = []
        if let provider { query.append(URLQueryItem(name: "provider", value: provider)) }
        return try await get("/api/tools/toolsets/\(name.pathEscaped)/models", query: query)
    }

    /// Choose the model one toolset backend runs on.
    func selectToolsetModel(name: String, model: String, provider: String? = nil) async throws {
        struct Ok: Decodable { var ok: Bool?; var name: String?; var model: String? }
        var body: [String: HermesValue] = ["model": .string(model)]
        if let provider { body["provider"] = .string(provider) }
        let response: Ok = try await put(
            "/api/tools/toolsets/\(name.pathEscaped)/model",
            body: body
        )
        _ = response
    }

    // MARK: - MCP servers

    /// Ask the gateway to connect to one MCP server and report its tools.
    func probeMcpServer(name: String, refresh: Bool = true) async throws -> McpProbeResult {
        try await post(
            "/api/mcp/servers/\(name.pathEscaped)/test",
            body: nil,
            query: refresh ? [URLQueryItem(name: "refresh", value: "true")] : []
        )
    }

    /// The per-tool filter of every MCP server.
    ///
    /// The filter lives in the server's own settings entry, so it is read
    /// out of the settings record. A server with no filter lets the agent
    /// use every tool it advertises.
    func mcpToolFilters() async throws -> [String: McpToolsFilter] {
        let record: McpConfigRecord = try await get("/api/config")
        var filters: [String: McpToolsFilter] = [:]
        for (name, _) in record.mcpServers ?? [:] {
            filters[name] = record.filter(for: name) ?? McpToolsFilter(include: nil, exclude: nil)
        }
        return filters
    }

    /// Write the per-tool filter of one MCP server.
    ///
    /// The gateway keeps the rest of the server entry — only the filter is
    /// replaced.
    func saveMcpServerToolFilter(name: String, filter: McpToolsFilter) async throws {
        struct Ok: Decodable { var ok: Bool?; var name: String?; var tools: McpToolsFilter? }
        var body: [String: HermesValue] = [:]
        if let include = filter.include {
            body["include"] = .array(include.map { .string($0) })
        }
        if let exclude = filter.exclude {
            body["exclude"] = .array(exclude.map { .string($0) })
        }
        let response: Ok = try await put("/api/mcp/servers/\(name.pathEscaped)/tools", body: body)
        _ = response
    }

    // MARK: - Agents (profiles)

    /// Create a profile on the gateway.
    @discardableResult
    func createAgentProfile(name: String, soul: String? = nil, cloneFromDefault: Bool = false) async throws -> String {
        struct Created: Decodable { var name: String?; var ok: Bool?; var path: String? }
        var body: [String: HermesValue] = ["name": .string(name)]
        if let soul { body["soul"] = .string(soul) }
        if cloneFromDefault { body["clone_from_default"] = .bool(true) }
        let response: Created = try await post("/api/profiles", body: body)
        return response.name ?? name
    }

    /// Rename a profile.
    func renameAgentProfile(name: String, newName: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var name: String? }
        let response: Ok = try await patch(
            "/api/profiles/\(name.pathEscaped)",
            body: ["new_name": .string(newName)]
        )
        _ = response
    }

    /// Delete a profile.
    func deleteAgentProfile(name: String) async throws {
        struct Ok: Decodable { var ok: Bool?; var path: String? }
        let response: Ok = try await delete("/api/profiles/\(name.pathEscaped)")
        _ = response
    }
}
