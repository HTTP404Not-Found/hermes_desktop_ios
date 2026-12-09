import Foundation
import Observation

/// The capabilities screens' own state.
///
/// The shared store owns the counts the hub shows; these screens need the
/// failure detail and the per-item reads behind them — a skill's SKILL.md,
/// a toolset's provider matrix, an MCP server's probe — so they talk to
/// the gateway through a client of their own.
@MainActor
@Observable
final class CapabilitiesStore {

    private(set) var skills: [SkillInfo] = []
    private(set) var toolsets: [ToolsetInfo] = []
    private(set) var mcpServers: [McpServerSummary] = []
    private(set) var profiles: [ProfileInfo] = []

    /// True once `client.profiles()` has answered successfully at least once.
    ///
    /// A failed load keeps the previous list, which is still empty before the
    /// first success: the Section store must not prune against that empty
    /// list, or one hiccup on the first load would erase every agent the
    /// user had filed. Deleting the last agent for real is a success with an
    /// empty list, which still sets this flag — emptying the sections there
    /// is the correct outcome.
    private(set) var profilesLoaded = false

    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredAPIKey: String?

    // MARK: - Loading

    /// Read every list the four screens show.
    ///
    /// The endpoints are independent, so one failing answer must not blank
    /// the other three: each list is kept on its own and the failures are
    /// reported together.
    func load(settings: AppSettings) async {
        await configure(settings)
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let skillList = Self.capture { try await self.client.skills() }
        async let toolsetList = Self.capture { try await self.client.toolsets() }
        async let mcpList = Self.capture { try await self.client.mcpServers() }
        async let profileList = Self.capture { try await self.client.profiles() }

        let (skills, toolsets, mcpServers, profiles) = await (skillList, toolsetList, mcpList, profileList)

        var problems: [String] = []
        switch skills {
        case .success(let value): self.skills = value
        case .failure(let error): problems.append("技能：\(Self.describe(error))")
        }
        switch toolsets {
        case .success(let value): self.toolsets = value
        case .failure(let error): problems.append("工具集：\(Self.describe(error))")
        }
        switch mcpServers {
        case .success(let value): self.mcpServers = value
        case .failure(let error): problems.append("MCP 伺服器：\(Self.describe(error))")
        }
        switch profiles {
        case .success(let value):
            self.profiles = value
            profilesLoaded = true
        case .failure(let error): problems.append("代理：\(Self.describe(error))")
        }

        errorMessage = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    /// Re-read the agent list after a create, a rename or a delete.
    func reloadProfiles() async {
        do {
            profiles = try await client.profiles()
            profilesLoaded = true
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    private func configure(_ settings: AppSettings) async {
        let baseURL = settings.normalizedServerURL
        let apiKey = settings.apiKey
        guard configuredBaseURL != baseURL || configuredAPIKey != apiKey else { return }
        configuredBaseURL = baseURL
        configuredAPIKey = apiKey
        await client.configure(baseURL: baseURL, apiKey: apiKey)
    }

    // MARK: - Switches

    /// Switch one skill on or off.
    func setSkillEnabled(_ skill: SkillInfo, enabled: Bool) async {
        guard let index = skills.firstIndex(where: { $0.name == skill.name }) else { return }
        let previous = skills[index].enabled
        skills[index].enabled = enabled
        do {
            try await client.setSkillEnabled(name: skill.name, enabled: enabled)
        } catch {
            skills[index].enabled = previous
            errorMessage = Self.describe(error)
        }
    }

    /// Switch a batch of skills on or off.
    ///
    /// The gateway stores the disabled list as one config value, so the
    /// writes go out one by one — the desktop serializes them the same way.
    func setSkillsEnabled(_ skills: [SkillInfo], enabled: Bool) async {
        for skill in skills {
            await setSkillEnabled(skill, enabled: enabled)
        }
    }

    /// Lock a skill against the agent's own edits.
    func setSkillLocked(_ skill: SkillInfo, locked: Bool) async {
        guard let index = skills.firstIndex(where: { $0.name == skill.name }) else { return }
        let previous = skills[index].locked
        skills[index].locked = locked
        do {
            try await client.toggleSkillLock(name: skill.name, locked: locked)
        } catch {
            skills[index].locked = previous
            errorMessage = Self.describe(error)
        }
    }

    /// Switch one toolset on or off.
    func setToolsetEnabled(_ toolset: ToolsetInfo, enabled: Bool) async {
        guard let index = toolsets.firstIndex(where: { $0.name == toolset.name }) else { return }
        let previous = toolsets[index].enabled
        toolsets[index].enabled = enabled
        do {
            try await client.setToolsetEnabled(name: toolset.name, enabled: enabled)
        } catch {
            toolsets[index].enabled = previous
            errorMessage = Self.describe(error)
        }
    }

    /// Switch one MCP server on or off.
    func setMcpServerEnabled(_ server: McpServerSummary, enabled: Bool) async {
        guard let index = mcpServers.firstIndex(where: { $0.name == server.name }) else { return }
        let previous = mcpServers[index].enabled
        mcpServers[index].enabled = enabled
        do {
            try await client.setMcpServerEnabled(name: server.name, enabled: enabled)
        } catch {
            mcpServers[index].enabled = previous
            errorMessage = Self.describe(error)
        }
    }

    /// Run a toolset provider's own install hook.
    ///
    /// The gateway spawns it as a background action; the answer is the
    /// action's name (apps/desktop/src/api/toolsets.ts, runToolsetPostSetup).
    func runToolsetPostSetup(name: String, key: String) async throws -> String? {
        try await client.runToolsetPostSetup(name: name, key: key)
    }
    // MARK: - Skills

    /// The full SKILL.md of one skill.
    func skillContent(name: String) async throws -> String {
        try await client.skillContent(name: name)
    }

    /// The editable text of a learned skill.
    func skillNode(name: String) async throws -> SkillLearningNode {
        try await client.skillLearningNode(name: name)
    }

    /// Write a learned skill's text back.
    func saveSkillContent(name: String, content: String) async throws {
        try await client.writeSkillLearningNode(name: name, content: content)
    }

    // MARK: - Toolsets

    /// The provider matrix of one toolset.
    func toolsetConfig(name: String) async throws -> ToolsetConfigResponse {
        try await client.toolsetConfig(name: name)
    }

    /// Put one toolset on one provider.
    func chooseToolsetProvider(name: String, provider: String) async throws {
        try await client.selectToolsetProvider(name: name, provider: provider)
    }

    /// The models one toolset backend can run on.
    func toolsetModels(name: String, provider: String? = nil) async throws -> ToolsetModelsResponse {
        try await client.toolsetModels(name: name, provider: provider)
    }

    /// Put one toolset on one model.
    func chooseToolsetModel(name: String, model: String, provider: String?) async throws {
        try await client.selectToolsetModel(name: name, model: model, provider: provider)
    }

    // MARK: - MCP servers

    /// What the last probe of each server found.
    private(set) var probes: [String: McpProbeResult] = [:]
    /// The servers the gateway is connecting to right now.
    private(set) var probing: Set<String> = []

    /// Probe one server and remember what it found, so the list and the
    /// detail screen read the same answer.
    func probe(_ server: McpServerSummary) async {
        probing.insert(server.name)
        defer { probing.remove(server.name) }

        do {
            probes[server.name] = try await client.probeMcpServer(name: server.name)
        } catch {
            let message = Self.describe(error)
            errorMessage = message
            probes[server.name] = McpProbeResult(ok: false, error: message)
        }
    }

    /// Probe every server the user has switched on.
    func probeAll() async {
        for server in mcpServers where server.isEnabled {
            await probe(server)
        }
    }

    /// The per-tool filter of each MCP server.
    private(set) var toolFilters: [String: McpToolsFilter] = [:]
    /// Set when the filter could not be read — the phone then must not
    /// guess a mode it would overwrite.
    private(set) var toolFilterError: String?

    /// Read the per-tool filters of every MCP server.
    func loadToolFilters() async {
        do {
            toolFilters = try await client.mcpToolFilters()
            toolFilterError = nil
        } catch {
            toolFilterError = Self.describe(error)
        }
    }

    /// Switch one tool of one MCP server on or off.
    func setToolEnabled(_ server: McpServerSummary, tool: String) async {
        let current = toolFilters[server.name] ?? McpToolsFilter(include: nil, exclude: nil)
        let next = current.toggling(tool)

        do {
            try await client.saveMcpServerToolFilter(name: server.name, filter: next)
            toolFilters[server.name] = next
        } catch {
            toolFilterError = Self.describe(error)
        }
    }

    // MARK: - Agents

    /// The SOUL.md of one agent.
    func profileSoul(name: String) async throws -> String {
        try await client.profileSoul(name: name)
    }

    /// Write an agent's SOUL.md back.
    func saveProfileSoul(name: String, content: String) async throws {
        try await client.updateProfileSoul(name: name, content: content)
    }

    /// Create an agent on the gateway.
    func createAgent(name: String, soul: String?, cloneFromDefault: Bool = false) async throws {
        _ = try await client.createAgentProfile(name: name, soul: soul, cloneFromDefault: cloneFromDefault)
        await reloadProfiles()
    }

    /// Rename an agent.
    func renameAgent(name: String, to newName: String) async throws {
        try await client.renameAgentProfile(name: name, newName: newName)
        await reloadProfiles()
    }

    /// Delete an agent.
    func deleteAgent(name: String) async throws {
        try await client.deleteAgentProfile(name: name)
        await reloadProfiles()
    }

    // MARK: - Helpers

    /// Surface a failure the screen could not handle on its own.
    func report(_ error: Error) {
        errorMessage = Self.describe(error)
    }

    private nonisolated static func capture<T>(_ work: () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }

    private static func describe(_ error: Error) -> String {
        HermesStore.describe(error)
    }
}
