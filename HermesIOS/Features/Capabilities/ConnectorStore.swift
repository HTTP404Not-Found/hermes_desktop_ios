import Foundation
import Observation
import SwiftUI

/// The connector directory behind the phone's 連接器 screen.
///
/// The desktop reads four connector sources over the gateway socket (the
/// connector list, the catalogue, the accounts and the policy) plus the local
/// MCP server list over REST. A phone needs the same join, so it lives here
/// rather than in the shared store.
@MainActor
@Observable
final class ConnectorStore {

    // MARK: - State

    private(set) var cards: [ConnectorCard] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// The connectors a write is in flight for.
    private(set) var busyIDs: Set<String> = []
    /// The consent page a sign-in opened, if any.
    var pendingAuthURL: URL?
    /// A short confirmation of the last write.
    private(set) var notice: String?
    /// The tools one connector offers, once its list has been read.
    private(set) var toolLists: [String: [ConnectorToolRow]] = [:]
    private(set) var toolsLoadingIDs: Set<String> = []
    private(set) var toolsError: String?
    /// The gateway's log lines, read for a connector that cannot connect.
    private(set) var logs: [String]?
    private(set) var isLoadingLogs = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredToken: String?
    /// The settings the directory was last read with; a write re-reads with
    /// them instead of asking the view for them again.
    @ObservationIgnored private var settings: AppSettings?
    @ObservationIgnored private var localServers: [ConnectorMCPServer] = []
    @ObservationIgnored private var disabledToolsByConnector: [String: [String]] = [:]

    // MARK: - Reading

    func configure(_ settings: AppSettings) async {
        self.settings = settings
        let baseURL = settings.normalizedServerURL
        let token = settings.apiKey
        guard configuredBaseURL != baseURL || configuredToken != token else { return }
        configuredBaseURL = baseURL
        configuredToken = token
        await client.configure(baseURL: baseURL, apiKey: token)
        await MarketplaceGateway.shared.configure(baseURL: baseURL, token: token)
    }

    /// Read every connector source and re-derive the cards.
    func load(_ settings: AppSettings) async {
        await configure(settings)
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        async let localTask: [ConnectorMCPServer] = (try? await client.connectorMCPServers()) ?? []

        var catalog: [ConnectorCatalogRow] = []
        var list: [ConnectorListRow] = []
        var accounts: [ConnectorAccountRow] = []
        var policy: ConnectorPolicyResult?
        var runtime: [MCPRuntimeRow] = []
        var listFailure: String?

        do {
            let result: ConnectorsListResult = try await rpc(
                "connectors.list",
                ["owner": MarketplaceRPC.accountOwner],
                as: ConnectorsListResult.self
            )
            list = result.connectors ?? []
        } catch {
            listFailure = MarketplaceRPC.describe(error, feature: "連接器目錄")
        }

        if let result: ConnectorsCatalogResult = try? await rpc(
            "connectors.catalog",
            [:],
            as: ConnectorsCatalogResult.self
        ) {
            catalog = result.connectors ?? []
        }

        if let result: ConnectorAccountsResult = try? await rpc(
            "connectors.accounts",
            [:],
            as: ConnectorAccountsResult.self
        ) {
            accounts = result.accounts ?? []
        }

        var policyView = ConnectorPolicyView.read(nil)
        if let result: ConnectorPolicyResult = try? await rpc(
            "connectors.policy.get",
            [:],
            as: ConnectorPolicyResult.self
        ) {
            policy = result
            policyView = ConnectorPolicyView.read(result)
        }

        if let result: MCPRuntimeResult = try? await rpc(
            "mcp.servers.status",
            [:],
            as: MCPRuntimeResult.self
        ) {
            runtime = result.servers ?? []
        }

        let local = await localTask
        localServers = local
        disabledToolsByConnector = policyView.memberDisabledTools
        cards = ConnectorDerive.cards(
            catalog: catalog,
            list: list,
            accounts: accounts,
            policy: policy,
            localServers: local,
            runtime: runtime
        )

        // The hosted list is the half a newer gateway may not have. When it
        // answered, the directory is usable even if one of the side reads
        // failed, so the notice stays out of the way.
        errorMessage = listFailure
    }

    // MARK: - Grouping

    /// The cards of one section, in the order the desktop prints them.
    func cards(in group: ConnectorGroup) -> [ConnectorCard] {
        Self.sorted(cards.filter { $0.group == group })
    }

    /// The order a section reads in: the states that need a look come first,
    /// then the name.
    static func sorted(_ list: [ConnectorCard]) -> [ConnectorCard] {
        list.sorted { lhs, rhs in
            let lhsRank = stateRank(lhs.state)
            let rhsRank = stateRank(rhs.state)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.name.localizedCompare(rhs.name) == .orderedAscending
        }
    }

    /// The categories the loaded cards carry. The filter is data-derived: a
    /// phone never invents a category the gateway did not report.
    var categories: [String] {
        var seen = Set<String>()
        var output: [String] = []
        for card in cards where seen.insert(card.category).inserted {
            output.append(card.category)
        }
        return output.sorted {
            if $0 == "本機" { return false }
            if $1 == "本機" { return true }
            return $0.localizedCompare($1) == .orderedAscending
        }
    }

    func card(id: String) -> ConnectorCard? {
        cards.first { $0.id == id }
    }

    private static func stateRank(_ state: ConnectorState) -> Int {
        switch state {
        case .broken: return 0
        case .expired: return 1
        case .unknown: return 2
        case .connecting: return 3
        case .connected: return 4
        case .available: return 5
        case .off: return 6
        }
    }

    // MARK: - Hosted verbs

    /// Connect, reconnect or sign in again. The gateway mints the consent
    /// page; the phone opens it and re-reads the connector afterwards.
    func runVerb(_ card: ConnectorCard) async {
        guard card.residency == .hosted else {
            await runLocalVerb(card)
            return
        }

        switch card.verb {
        case .connect, .reconnect, .tryAgain:
            await connect(card, reconnect: card.verb != .connect)
        case .stopWaiting:
            await giveUp(card)
        case .turnBackOn:
            await setEnabled(card, enabled: true)
        case .authenticate:
            await connect(card, reconnect: false)
        case .openLogs:
            await openLogs(card)
        case .none:
            break
        }
    }
    func connect(_ card: ConnectorCard, reconnect: Bool) async {
        await withBusy(card.id) {
            pendingAuthURL = nil
            do {
                var params: [String: HermesValue] = [
                    "connectors": .array([.string(card.slug)]),
                    "owner": MarketplaceRPC.accountOwner,
                    "reconnect": .bool(reconnect),
                ]
                // A reconnect names the account it repairs; a new sign-in does
                // not need one.
                if reconnect, let account = card.accounts.first {
                    params["connection_id"] = .string(account.connectionId)
                }
                let result: ConnectorsConnectResult = try await rpc(
                    "connectors.connect",
                    params,
                    as: ConnectorsConnectResult.self
                )

                if let url = result.targets?.compactMap({ $0.connectUrl }).first,
                   let web = MarketplaceLink.webURL(from: url) {
                    pendingAuthURL = web
                } else if let note = result.note, !note.isEmpty {
                    notice = note
                }
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "連結 \(card.name)")
            }
        }
    }

    /// Stop waiting for a sign-in that never came back.
    func giveUp(_ card: ConnectorCard) async {
        await withBusy(card.id) {
            do {
                if let account = card.accounts.first {
                    try await rpc(
                        "connectors.accounts.remove",
                        ["connection_id": .string(account.connectionId)],
                        as: ConnectorAccountRow.self
                    )
                }
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "停止等待")
            }
        }
    }

    /// Switch a hosted connector on or off through the connector policy.
    func setEnabled(_ card: ConnectorCard, enabled: Bool) async {
        await withBusy(card.id) {
            do {
                let revision = try await memberRevision()
                let change: HermesValue = .object([
                    "type": .string("connector"),
                    "connector": .string(card.slug),
                    "enabled": .bool(enabled),
                ])
                let _: ConnectorPolicySetResult = try await rpc(
                    "connectors.policy.set",
                    [
                        "change": change,
                        "expected_revision": .string(revision),
                    ],
                    as: ConnectorPolicySetResult.self
                )
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "切換 \(card.name)")
            }
        }
    }

    /// Drop one account of a hosted connector.
    func disconnect(_ account: ConnectorAccount) async {
        await withBusy("hosted:\(account.connector)") {
            do {
                let _: ConnectorAccountsRemoveResult = try await rpc(
                    "connectors.accounts.remove",
                    ["connection_id": .string(account.connectionId)],
                    as: ConnectorAccountsRemoveResult.self
                )
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "取消連結")
            }
        }
    }

    /// Give an account another name.
    func rename(_ account: ConnectorAccount, to alias: String) async {
        await withBusy("hosted:\(account.connector)") {
            do {
                let _: ConnectorAccountRow = try await rpc(
                    "connectors.accounts.rename",
                    [
                        "connection_id": .string(account.connectionId),
                        "alias": .string(alias),
                    ],
                    as: ConnectorAccountRow.self
                )
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "重新命名")
            }
        }
    }

    // MARK: - Local verbs

    private func runLocalVerb(_ card: ConnectorCard) async {
        switch card.verb {
        case .authenticate:
            await authenticate(card)
        case .openLogs:
            await openLogs(card)
        default:
            break
        }
    }

    /// Switch a local server on or off.
    func setLocalEnabled(_ card: ConnectorCard, enabled: Bool) async {
        await withBusy(card.id) {
            do {
                try await client.setConnectorMCPServerEnabled(name: card.slug, enabled: enabled)
                await loadOnly()
            } catch {
                errorMessage = HermesStore.describe(error)
            }
        }
    }

    /// Take a local server off this machine.
    func removeLocalServer(_ card: ConnectorCard) async {
        await withBusy(card.id) {
            do {
                try await client.removeConnectorMCPServer(name: card.slug)
                await loadOnly()
            } catch {
                errorMessage = HermesStore.describe(error)
            }
        }
    }

    /// Add a server to this machine.
    func addLocalServer(name: String, url: String?, command: String?, args: [String], auth: String?) async -> Bool {
        let key = "local:\(name)"
        busyIDs.insert(key)
        defer { busyIDs.remove(key) }
        do {
            try await client.addConnectorMCPServer(name: name, url: url, command: command, args: args, auth: auth)
            await loadOnly()
            notice = "已加入 \(name)"
            return true
        } catch {
            errorMessage = HermesStore.describe(error)
            return false
        }
    }

    /// Start the MCP OAuth flow and hand back the consent page.
    func authenticate(_ card: ConnectorCard) async {
        await withBusy(card.id) {
            pendingAuthURL = nil
            do {
                let flow = try await client.startConnectorMCPOAuth(name: card.slug)
                if let url = flow.authorizationUrl, let web = MarketplaceLink.webURL(from: url) {
                    pendingAuthURL = web
                } else if let error = flow.error, !error.isEmpty {
                    errorMessage = error
                } else {
                    errorMessage = "這個伺服器沒有回傳驗證網址。"
                }
            } catch {
                errorMessage = HermesStore.describe(error)
            }
        }
    }

    // MARK: - Tools

    /// Read one connector's tools. A hosted connector lists them over the
    /// socket; a local server is probed over REST.
    func loadTools(for card: ConnectorCard, refresh: Bool = false) async {
        toolsLoadingIDs.insert(card.id)
        toolsError = nil
        defer { toolsLoadingIDs.remove(card.id) }

        do {
            if card.residency == .hosted {
                let result: ConnectorToolsResult = try await rpc(
                    "connectors.tools",
                    [
                        "slug": .string(card.slug),
                        "refresh": .bool(refresh),
                    ],
                    as: ConnectorToolsResult.self
                )
                toolLists[card.id] = result.tools ?? []
            } else {
                let result = try await client.testConnectorMCPServer(name: card.slug, refresh: refresh)
                if result.ok == false {
                    toolsError = result.error ?? "無法讀取這個伺服器的工具。"
                    return
                }
                toolLists[card.id] = (result.tools ?? []).map {
                    ConnectorToolRow(
                        slug: $0.name,
                        name: $0.name,
                        description: $0.description ?? "",
                        facet: $0.annotations?.readOnlyHint == true ? "read" : nil,
                        hints: nil,
                        categories: nil,
                        noAuth: nil,
                        deprecated: nil
                    )
                }
            }
        } catch {
            toolsError = MarketplaceRPC.describe(error, feature: "工具清單")
        }
    }

    /// Switch one tool of a hosted connector on or off.
    func setHostedTool(_ tool: ConnectorToolRow, card: ConnectorCard, enabled: Bool) async {
        await withBusy(card.id) {
            do {
                let revision = try await memberRevision()
                var disabled = currentDisabledTools(card)
                if enabled {
                    disabled.removeAll { $0 == tool.slug }
                } else if !disabled.contains(tool.slug) {
                    disabled.append(tool.slug)
                }
                let change: HermesValue = .object([
                    "type": .string("tools"),
                    "connector": .string(card.slug),
                    "disabled_tools": .array(disabled.map { .string($0) }),
                ])
                let _: ConnectorPolicySetResult = try await rpc(
                    "connectors.policy.set",
                    [
                        "change": change,
                        "expected_revision": .string(revision),
                    ],
                    as: ConnectorPolicySetResult.self
                )
                await loadOnly()
            } catch {
                errorMessage = MarketplaceRPC.describe(error, feature: "切換工具")
            }
        }
    }

    /// Switch one tool of a local server on or off. The gateway stores the
    /// filter as a whitelist or a denylist, and the mode never changes.
    func setLocalTool(_ tool: ConnectorToolRow, card: ConnectorCard, enabled: Bool) async {
        await withBusy(card.id) {
            do {
                let server = localServer(named: card.slug)
                if let included = server?.includedTools {
                    var names = included
                    if enabled {
                        if !names.contains(tool.name) { names.append(tool.name) }
                    } else {
                        names.removeAll { $0 == tool.name }
                    }
                    try await client.setConnectorMCPServerTools(
                        name: card.slug,
                        include: names,
                        exclude: nil
                    )
                } else {
                    var names = server?.excludedTools ?? []
                    if enabled {
                        names.removeAll { $0 == tool.name }
                    } else if !names.contains(tool.name) {
                        names.append(tool.name)
                    }
                    try await client.setConnectorMCPServerTools(
                        name: card.slug,
                        include: nil,
                        exclude: names.isEmpty ? nil : names
                    )
                }
                await loadOnly()
            } catch {
                errorMessage = HermesStore.describe(error)
            }
        }
    }

    /// The tools a hosted connector currently has switched off.
    func currentDisabledTools(_ card: ConnectorCard) -> [String] {
        guard card.residency == .hosted else { return [] }
        return disabledToolsByConnector[card.slug] ?? []
    }

    /// Whether a tool of a local server is registered right now.
    func isLocalToolEnabled(_ tool: ConnectorToolRow, card: ConnectorCard) -> Bool {
        guard let server = localServer(named: card.slug) else { return true }
        if let included = server.includedTools {
            return included.contains(tool.name)
        }
        return !(server.excludedTools ?? []).contains(tool.name)
    }

    private func localServer(named name: String) -> ConnectorMCPServer? {
        localServers.first { $0.name == name }
    }

    /// The endpoint a local server talks to, for the detail screen.
    func localServerTarget(_ name: String) -> String? {
        guard let server = localServer(named: name) else { return nil }
        let target = server.target
        return target.isEmpty ? nil : target
    }

    // MARK: - Logs

    /// The gateway's log lines, for a connector that cannot connect.
    func loadLogs() async -> [String] {
        guard let response = try? await client.logs(lines: 200) else { return [] }
        return response.lines ?? []
    }

    /// Read the log into the store, where the action sheet shows it.
    func openLogs(_ card: ConnectorCard) async {
        isLoadingLogs = true
        logs = await loadLogs()
        isLoadingLogs = false
    }

    // MARK: - Helpers

    private func rpc<T: Decodable>(
        _ method: String,
        _ params: [String: HermesValue],
        as type: T.Type
    ) async throws -> T {
        try await MarketplaceGateway.shared.call(method, params, as: type)
    }

    /// The revision the policy write is checked against.
    private func memberRevision() async throws -> String {
        let policy: ConnectorPolicyResult = try await rpc(
            "connectors.policy.get",
            [:],
            as: ConnectorPolicyResult.self
        )
        guard let revision = ConnectorPolicyView.read(policy).memberRevision else {
            throw HermesError.missingCapability("連接器規則（policy）")
        }
        return revision
    }

    /// Re-read the directory without the loading flag: a write already shows
    /// its own progress.
    private func loadOnly() async {
        guard let settings else { return }
        await load(settings)
    }

    /// Mark one connector busy while its write runs. The write reports its own
    /// failure, so the wrapper only owns the busy flag.
    private func withBusy(_ id: String, _ work: () async -> Void) async {
        busyIDs.insert(id)
        defer { busyIDs.remove(id) }
        await work()
    }

    func clearError() {
        errorMessage = nil
    }

    func clearNotice() {
        notice = nil
    }
}

// MARK: - Policy write

struct ConnectorPolicySetResult: Decodable {
    var revision: String?
}

struct ConnectorAccountsRemoveResult: Decodable {
    var connectionId: String?
    var connector: String?
    var status: String?
}
