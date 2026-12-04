import Foundation
import SwiftUI

// MARK: - Card vocabulary

/// How a connector reaches the agent.
enum ConnectorKind: String, Hashable {
    /// A connector the platform hosts.
    case managed
    /// An MCP server the user configured on this machine.
    case mcpCustom
    /// An MCP server an installed plugin brought.
    case mcpPlugin

    var label: String {
        switch self {
        case .managed: return "Managed"
        case .mcpCustom: return "MCP · 自訂"
        case .mcpPlugin: return "MCP · 外掛"
        }
    }
}

/// Where the connector runs.
enum ConnectorResidency: String, Hashable {
    case hosted
    case local
}

/// The connection state the desktop's `derive.ts` derives.
enum ConnectorState: String, Hashable {
    case available
    case connected
    case connecting
    case expired
    case broken
    case off
    case unknown

    var label: String {
        switch self {
        case .available: return "可用"
        case .connected: return "已連結"
        case .connecting: return "連結中"
        case .expired: return "存取已過期"
        case .broken: return "無法連結"
        case .off: return "已關閉"
        case .unknown: return "狀態不明"
        }
    }

    var tint: Color {
        switch self {
        case .available: return Primitive.blue
        case .connected: return Palette.badgeGreen
        case .connecting: return Primitive.cyan
        case .expired: return Palette.badgeAmber
        case .broken: return Palette.badgeRed
        case .off: return Palette.textTertiary
        case .unknown: return Palette.textSecondary
        }
    }
}

/// The verb a connector card offers.
enum ConnectorVerb: String, Hashable {
    case connect
    case authenticate
    case reconnect
    case openLogs
    case tryAgain
    case stopWaiting
    case turnBackOn

    var label: String {
        switch self {
        case .connect: return "連結"
        case .authenticate: return "驗證"
        case .reconnect: return "重新連結"
        case .openLogs: return "查看記錄"
        case .tryAgain: return "再試一次"
        case .stopWaiting: return "停止等待"
        case .turnBackOn: return "重新開啟"
        }
    }

    var systemImage: String {
        switch self {
        case .connect: return "link"
        case .authenticate: return "key.fill"
        case .reconnect: return "arrow.clockwise"
        case .openLogs: return "doc.text.magnifyingglass"
        case .tryAgain: return "arrow.clockwise.circle"
        case .stopWaiting: return "xmark.circle"
        case .turnBackOn: return "power"
        }
    }
}

/// The section a connector card lands in.
enum ConnectorGroup: String, CaseIterable, Identifiable {
    case connected
    case available
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connected: return "已連結"
        case .available: return "可用"
        case .off: return "已關閉"
        }
    }
}

// MARK: - Card

/// One connector, as the phone shows it.
struct ConnectorCard: Identifiable, Hashable {
    /// `hosted:<slug>` or `local:<name>` — the desktop keys cards the same way.
    var id: String
    var slug: String
    var name: String
    var details: String?
    var kind: ConnectorKind
    var residency: ConnectorResidency
    var state: ConnectorState
    /// The one fact line the desktop prints under the name.
    var fact: String?
    var verb: ConnectorVerb?
    var category: String
    var accounts: [ConnectorAccount]
    var toolCount: Int?
    var toolsOn: Int?
    var isEnabled: Bool
    var pluginName: String?
    var statusReason: String?

    var isLocal: Bool { residency == .local }

    var group: ConnectorGroup {
        switch state {
        case .available: return .available
        case .off: return .off
        default: return .connected
        }
    }
}

/// One signed-in account of a hosted connector.
struct ConnectorAccount: Identifiable, Hashable {
    var connectionId: String
    var connector: String
    var status: String
    var label: String
    var alias: String?
    var active: Bool
    var createdAt: String?

    var id: String { connectionId }
    var displayName: String { alias ?? label }
}

// MARK: - Gateway payloads

struct ConnectorsListResult: Decodable {
    var available: Bool?
    var connectors: [ConnectorListRow]?
}

struct ConnectorListRow: Decodable {
    var connector: String
    var enabled: Bool?
    var connected: Bool?
    var connectionStatus: String?
    var statusReason: String?
    var gatewayDisabledTools: [String]?
}

struct ConnectorsCatalogResult: Decodable {
    var connectors: [ConnectorCatalogRow]?
}

struct ConnectorCatalogRow: Decodable {
    var slug: String
    var name: String?
    var description: String?
    var category: String?
    var logoUrl: String?
}

struct ConnectorAccountsResult: Decodable {
    var accounts: [ConnectorAccountRow]?
}

struct ConnectorAccountRow: Decodable {
    var connectionId: String
    var connector: String
    var status: String
    var statusReason: String?
    var label: String?
    var alias: String?
    var active: Bool?
    var disabled: Bool?
    var createdAt: String?
}

struct ConnectorPolicyResult: Decodable {
    var layers: [ConnectorPolicyLayer]?
}

struct ConnectorPolicyLayer: Decodable {
    var kind: String
    var revision: String
    var body: ConnectorPolicyBody?
}

struct ConnectorPolicyBody: Decodable {
    var mode: String?
    var connectors: [String]?
    var disabledConnectors: [String]?
    var tools: [String: [String]]?
    var tags: ConnectorPolicyTags?
}

struct ConnectorPolicyTags: Decodable {
    var enable: [String]?
    var disable: [String]?
}

struct ConnectorToolsResult: Decodable {
    var connector: String?
    var toolkitVersion: String?
    var etag: String?
    var fetchedAt: Double?
    var source: String?
    var stale: Bool?
    var tools: [ConnectorToolRow]?
}

struct ConnectorToolRow: Decodable, Identifiable, Hashable {
    var slug: String
    var name: String
    var description: String
    var facet: String?
    var hints: [String]?
    var categories: [String]?
    var noAuth: Bool?
    var deprecated: Bool?

    var id: String { slug }
}

struct ConnectorsConnectResult: Decodable {
    var opId: String?
    var seq: Int?
    var settled: Bool?
    var status: String?
    var note: String?
    var targets: [ConnectionOperationTarget]?
}

struct ConnectionOperationTarget: Decodable {
    var name: String
    var kind: String?
    var action: String?
    var state: String?
    var detail: String?
    var instructions: String?
    var connectUrl: String?
    var connectionId: String?
    var alias: String?
}

// MARK: - Local MCP servers

/// One locally configured MCP server, as the gateway's server list reports it.
struct ConnectorMCPServer: Decodable, Identifiable, Hashable {
    var name: String
    var transport: String?
    var url: String?
    var command: String?
    var args: [String]?
    var env: [String: String]?
    var auth: String?
    var enabled: Bool?
    /// The include/exclude filter, which the gateway stores as an object.
    var tools: FlexibleValue?
    var source: String?
    var plugin: String?
    var description: String?

    var id: String { name }

    var isPluginProvided: Bool { source == "plugin" }

    /// The filter's whitelist, when the server stores one.
    var includedTools: [String]? {
        tools?.object?["include"]?.array?.compactMap(\.string)
    }

    /// The filter's denylist, when the server stores one.
    var excludedTools: [String]? {
        tools?.object?["exclude"]?.array?.compactMap(\.string)
    }

    /// The endpoint the server talks to.
    var target: String {
        if let url, !url.isEmpty { return url }
        let parts = ([command].compactMap { $0 } + (args ?? []))
        return parts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

struct MCPRuntimeResult: Decodable {
    var servers: [MCPRuntimeRow]?
    var checkedAt: Double?
}

struct MCPRuntimeRow: Decodable, Identifiable, Hashable {
    var name: String
    var transport: String?
    var tools: Int?
    var connected: Bool?
    var disabled: Bool?
    var status: String?
    var source: String?
    var plugin: String?
    var needsAuth: Bool?

    var id: String { name }
}

struct MCPTestResult: Decodable {
    var ok: Bool?
    var error: String?
    var tools: [MCPToolInfo]?
    var prompts: Int?
    var resources: Int?
}

struct MCPToolInfo: Decodable, Identifiable, Hashable {
    var name: String
    var description: String?
    var annotations: MCPAnnotations?

    var id: String { name }
}

struct MCPAnnotations: Decodable, Hashable {
    var destructiveHint: Bool?
    var idempotentHint: Bool?
    var openWorldHint: Bool?
    var readOnlyHint: Bool?
}

struct MCPOAuthFlowResult: Decodable {
    var flowId: String?
    var serverName: String?
    var status: String?
    var authorizationUrl: String?
    var error: String?
}

// MARK: - Derivation

/// The desktop's `derive.ts`, ported.
///
/// The desktop joins the gateway's four connector reads (list, catalogue,
/// accounts, policy) into one card per app; a phone needs the same join, with
/// the local MCP servers folded in as the cards they are.
enum ConnectorDerive {

    static func cards(
        catalog: [ConnectorCatalogRow],
        list: [ConnectorListRow],
        accounts: [ConnectorAccountRow],
        policy: ConnectorPolicyResult?,
        localServers: [ConnectorMCPServer],
        runtime: [MCPRuntimeRow]
    ) -> [ConnectorCard] {
        let policyView = ConnectorPolicyView.read(policy)
        var output = hostedCards(
            catalog: catalog,
            list: list,
            accounts: accounts,
            policy: policyView
        )
        output.append(contentsOf: localCards(servers: localServers, runtime: runtime))
        return output
    }

    // MARK: Hosted

    private static func hostedCards(
        catalog: [ConnectorCatalogRow],
        list: [ConnectorListRow],
        accounts: [ConnectorAccountRow],
        policy: ConnectorPolicyView
    ) -> [ConnectorCard] {
        var slugs = Set(catalog.map(\.slug))
        for row in list where !row.connector.isEmpty {
            slugs.insert(row.connector)
        }

        return slugs.sorted().compactMap { slug in
            let entry = catalog.first { $0.slug == slug }
            let row = list.first { $0.connector == slug }
            let mine = accountsFor(accounts, slug: slug)
            let account = mine.first

            let disabledTools = policy.memberDisabledTools[slug]
                ?? row?.gatewayDisabledTools
                ?? []
            let enabled = policy.memberAllows(slug) && (row?.enabled ?? true)
            let orgLocked = policy.orgLocks(slug)
            let connected = account != nil || (row?.connected ?? false)
            let status = account?.status ?? row?.connectionStatus

            let state: ConnectorState
            var verb: ConnectorVerb?

            if orgLocked {
                state = .off
            } else if !enabled {
                state = .off
                verb = .turnBackOn
            } else if !connected {
                state = .available
                verb = .connect
            } else {
                switch status {
                case "active":
                    state = .connected
                case "expired", "inactive", "revoked":
                    state = .expired
                    verb = .reconnect
                case "failed":
                    state = .broken
                    verb = .tryAgain
                case "pending":
                    state = .connecting
                    verb = .stopWaiting
                default:
                    state = .unknown
                }
            }

            let name = entry?.name ?? MarketplaceNaming.connectorTitle(slug)
            let fact: String?
            if state == .connected, !disabledTools.isEmpty {
                fact = "\(disabledTools.count) 個工具已關閉"
            } else {
                fact = nil
            }

            return ConnectorCard(
                id: "hosted:\(slug)",
                slug: slug,
                name: name,
                details: entry?.description,
                kind: .managed,
                residency: .hosted,
                state: state,
                fact: fact,
                verb: verb,
                category: entry?.category ?? "其他",
                accounts: mine.map(ConnectorAccount.init(row:)),
                toolCount: nil,
                toolsOn: nil,
                isEnabled: enabled,
                pluginName: nil,
                statusReason: account?.statusReason ?? row?.statusReason
            )
        }
    }

    private static func accountsFor(_ accounts: [ConnectorAccountRow], slug: String) -> [ConnectorAccountRow] {
        accounts
            .filter { $0.connector == slug && $0.disabled != true }
            .sorted { lhs, rhs in
                let lhsRank = (lhs.active ?? false) ? 0 : 1
                let rhsRank = (rhs.active ?? false) ? 0 : 1
                if lhsRank != rhsRank { return lhsRank < rhsRank }
                return (lhs.createdAt ?? "") > (rhs.createdAt ?? "")
            }
    }

    // MARK: Local

    private static func localCards(servers: [ConnectorMCPServer], runtime: [MCPRuntimeRow]) -> [ConnectorCard] {
        servers.map { server in
            let live = runtime.first { $0.name == server.name }
            let enabled = server.enabled ?? true

            let status: String
            if !enabled {
                status = "off"
            } else if live?.needsAuth == true {
                status = "needs-auth"
            } else {
                switch live?.status {
                case "connected": status = "ok"
                case "failed": status = "error"
                case "connecting": status = "probing"
                case "disabled": status = "off"
                default: status = "unknown"
                }
            }

            let state: ConnectorState
            var verb: ConnectorVerb?

            switch status {
            case "error":
                state = .broken
                verb = .openLogs
            case "needs-auth":
                state = .broken
                verb = .authenticate
            case "off":
                state = .off
            case "ok":
                state = .connected
            default:
                state = .connecting
            }

            let total = live?.tools
            let toolsOn = enabledToolCount(server: server, total: total)
            let fact: String?
            if state == .connected, let total {
                if let toolsOn, toolsOn < total {
                    fact = "\(total) 個工具，\(toolsOn) 個開啟"
                } else {
                    fact = "\(total) 個工具"
                }
            } else {
                fact = nil
            }

            let title = server.name.contains("__")
                ? String(server.name.split(separator: "__").last ?? "")
                : server.name

            return ConnectorCard(
                id: "local:\(server.name)",
                slug: server.name,
                name: MarketplaceNaming.connectorTitle(title),
                details: server.description,
                kind: server.isPluginProvided ? .mcpPlugin : .mcpCustom,
                residency: .local,
                state: state,
                fact: fact,
                verb: verb,
                category: "本機",
                accounts: [],
                toolCount: total,
                toolsOn: toolsOn,
                isEnabled: enabled,
                pluginName: server.plugin,
                statusReason: nil
            )
        }
    }

    /// How many of the server's tools are registered right now. The gateway
    /// stores the filter, not the discovered set, so the count comes from
    /// whichever of the two lists the server keeps.
    private static func enabledToolCount(server: ConnectorMCPServer, total: Int?) -> Int? {
        if let included = server.includedTools {
            return included.count
        }
        if let excluded = server.excludedTools, let total {
            return max(0, total - excluded.count)
        }
        return total
    }
}

// MARK: - Policy

/// The connector policy, as the desktop's `join.ts` reads it.
struct ConnectorPolicyView {
    var memberRevision: String?
    var memberAllowsAll = true
    var memberDisabledTools: [String: [String]] = [:]
    var orgLockedConnectors: Set<String> = []

    func memberAllows(_ slug: String) -> Bool {
        memberAllowsAll && !orgLockedConnectors.contains(slug)
    }

    func orgLocks(_ slug: String) -> Bool {
        orgLockedConnectors.contains(slug)
    }

    static func read(_ result: ConnectorPolicyResult?) -> ConnectorPolicyView {
        guard let layers = result?.layers else {
            return ConnectorPolicyView()
        }

        var view = ConnectorPolicyView()
        let member = layers.first { $0.kind == "member" }
        let others = layers.filter { $0.kind != "member" }

        if let member {
            view.memberRevision = member.revision
            let body = member.body
            switch body?.mode {
            case "allow":
                view.memberAllowsAll = false
                let allowed = Set(body?.connectors ?? [])
                view.memberDisabledTools = body?.tools ?? [:]
                var locked = Set<String>()
                for layer in others {
                    let layerAllowed = Set(layer.body?.connectors ?? [])
                    let layerDenied = Set(layer.body?.disabledConnectors ?? [])
                    locked.formUnion(allowed.subtracting(layerAllowed))
                    locked.formUnion(layerDenied)
                }
                view.orgLockedConnectors = locked
            case "deny":
                view.memberAllowsAll = false
                view.memberDisabledTools = body?.tools ?? [:]
                view.orgLockedConnectors = Set(body?.disabledConnectors ?? [])
            case "deny-all":
                view.memberAllowsAll = false
                view.memberDisabledTools = [:]
                view.orgLockedConnectors = Set(layers.flatMap { $0.body?.disabledConnectors ?? [] })
            default:
                view.memberAllowsAll = true
                var locked = Set<String>()
                for layer in others {
                    let layerDenied = Set(layer.body?.disabledConnectors ?? [])
                    let layerAllowed = Set(layer.body?.connectors ?? [])
                    if layerAllowed.isEmpty {
                        locked.formUnion(layerDenied)
                    } else {
                        locked.formUnion(layerDenied.subtracting(layerAllowed))
                    }
                }
                view.orgLockedConnectors = locked
            }
        }

        return view
    }
}

extension ConnectorAccount {
    init(row: ConnectorAccountRow) {
        self.init(
            connectionId: row.connectionId,
            connector: row.connector,
            status: row.status,
            label: row.label ?? row.connector,
            alias: row.alias,
            active: row.active ?? false,
            createdAt: row.createdAt
        )
    }
}
