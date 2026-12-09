import Foundation

// MARK: - Config schema

/// `GET /api/config/schema` — the field list the desktop's Settings form
/// renders from. The iOS app uses it to learn which values a gateway of this
/// version actually understands (a voice-chat mode the backend does not know
/// must not appear in a picker).
struct SettingsConfigSchema: Codable, Hashable {
    struct Field: Codable, Hashable {
        var type: String?
        var category: String?
        var description: String?
        var options: [FlexibleValue]?
        var searchable: Bool?
        var clearable: Bool?

        /// The option labels a `select` field offers, in the backend's order.
        var optionLabels: [String] {
            (options ?? []).map { $0.display }.filter { !$0.isEmpty }
        }
    }

    var fields: [String: Field]?
    var categoryOrder: [String]?

    func field(_ key: String) -> Field? { fields?[key] }
}

// MARK: - Env catalog

/// `GET /api/env` answers a map of key → description; the shared
/// `EnvVarInfo` carries everything but the key itself, so the settings
/// screens keep their own entry.
struct EnvEntry: Identifiable, Hashable {
    var key: String
    var info: EnvVarInfo

    var id: String { key }
    var category: String { info.category ?? "other" }
    var isSet: Bool { info.isSet ?? false }
    var isPassword: Bool { info.isPassword ?? false }
    var displayName: String { info.providerLabel ?? info.provider ?? key }
}

// MARK: - Memory

/// `GET /api/memory` — the shared `MemoryStatus` stops at the active
/// provider and the built-in file counts; the settings screen also shows the
/// provider inventory and each provider's state.
struct SettingsMemoryStatus: Codable, Hashable {
    struct Provider: Codable, Identifiable, Hashable {
        var name: String
        var description: String?
        var available: Bool?
        var configured: Bool?
        var status: String?

        var id: String { name }
    }

    var active: String?
    var providers: [Provider]?
    var builtinFiles: [String: Int]?

    var memoryFileCount: Int { builtinFiles?["memory"] ?? 0 }
    var userFileCount: Int { builtinFiles?["user"] ?? 0 }
    var isExternalActive: Bool {
        guard let active, !active.isEmpty else { return false }
        return !["builtin", "default", "none", "local"].contains(active.lowercased())
    }
}

// MARK: - Delegation

/// `GET /api/delegation/routing`.
struct DelegationRouting: Codable, Hashable {
    struct Backend: Codable, Identifiable, Hashable {
        var name: String
        var label: String?
        var description: String?
        var available: Bool?
        var reason: String?
        var builtin: Bool?
        var routeKeys: [String]?

        var id: String { name }
        var displayLabel: String { label ?? name }
    }

    struct ModelRoute: Codable, Identifiable, Hashable {
        var name: String
        var description: String?
        var model: String?
        var provider: String?
        var baseUrl: String?
        var reasoningEffort: String?
        var serviceTier: String?
        var fallbackProviders: [String]?
        /// The masked credential the gateway sent. Handing it back restores
        /// the stored key instead of clearing it.
        var apiKey: String?
        /// The keys this renderer does not model. A save round-trips them, so a
        /// hand-written route keeps its own settings.
        var extra: [String: FlexibleValue]?

        var id: String { name }

        init(
            name: String,
            description: String? = nil,
            model: String? = nil,
            provider: String? = nil,
            baseUrl: String? = nil,
            reasoningEffort: String? = nil,
            serviceTier: String? = nil,
            fallbackProviders: [String]? = nil,
            apiKey: String? = nil,
            extra: [String: FlexibleValue]? = nil
        ) {
            self.name = name
            self.description = description
            self.model = model
            self.provider = provider
            self.baseUrl = baseUrl
            self.reasoningEffort = reasoningEffort
            self.serviceTier = serviceTier
            self.fallbackProviders = fallbackProviders
            self.apiKey = apiKey
            self.extra = extra
        }

        init(from decoder: Decoder) throws {
            let raw = try [String: FlexibleValue](from: decoder)
            name = raw["name"]?.string ?? ""
            description = raw["description"]?.string
            model = raw["model"]?.string
            provider = raw["provider"]?.string
            baseUrl = raw["base_url"]?.string
            reasoningEffort = raw["reasoning_effort"]?.string
            serviceTier = raw["service_tier"]?.string
            fallbackProviders = raw["fallback_providers"]?.array?.compactMap(\.string)
            apiKey = raw["api_key"]?.string
            let modelled: Set<String> = [
                "name", "description", "model", "provider", "base_url",
                "reasoning_effort", "service_tier", "fallback_providers", "api_key",
            ]
            let unknown = raw.filter { !modelled.contains($0.key) }
            extra = unknown.isEmpty ? nil : unknown
        }
    }

    struct ModelMap: Codable, Hashable {
        var options: [ModelRoute]?
        var defaultRoute: String?

        enum CodingKeys: String, CodingKey {
            case options
            case defaultRoute = "default"
        }
    }

    struct ProfileRoute: Codable, Identifiable, Hashable {
        var name: String
        var description: String?

        var id: String { name }
    }

    struct ProfileRoutes: Codable, Hashable {
        var profiles: [ProfileRoute]?
        var defaultRoute: String?

        enum CodingKeys: String, CodingKey {
            case profiles
            case defaultRoute = "default"
        }
    }

    var configured: String?
    var blockedReason: String?
    var backends: [Backend]?
    var modelMap: ModelMap?
    var profileRoutes: ProfileRoutes?
    var profiles: [String]?
}

// MARK: - OAuth

/// `GET /api/providers/oauth`.
struct OAuthProviderInfo: Codable, Identifiable, Hashable {
    struct Link: Codable, Hashable {
        var label: String?
        var url: String?
    }

    var id: String
    var name: String?
    var flow: String?
    var status: OAuthProviderStatus?
    var cliCommand: String?
    var docsUrl: String?
    var subtitle: String?
    var completion: String?
    var signInLabel: String?
    var signOutLabel: String?
    var disconnectable: Bool?
    var planNotice: String?
    var links: [Link]?

    var displayName: String { name ?? id }

    /// The real answer is the account record the provider reports; the bare
    /// word only exists on older gateways.
    var isSignedIn: Bool {
        guard let status else { return false }
        if let loggedIn = status.loggedIn { return loggedIn }
        return (status.legacyState ?? "").lowercased() == "connected"
    }
}

/// `status` on `GET /api/providers/oauth`.
///
/// The gateway sends the account record — `{"logged_in", "source",
/// "token_preview", "has_refresh_token", …}` — not a word. Declaring it as
/// `String?` threw `typeMismatch` and took the whole providers page down with
/// it, and even ignoring that, `"connected"` never matched, so no provider ever
/// looked signed in. A bare word is still accepted for older gateways.
struct OAuthProviderStatus: Codable, Hashable {
    var loggedIn: Bool?
    var source: String?
    var sourceLabel: String?
    var tokenPreview: String?
    var freeTier: Bool?
    var accountTier: String?
    /// Set only when the gateway answered with a bare word.
    var legacyState: String?

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let text = try? single.decode(String.self) {
            legacyState = text
            loggedIn = text.lowercased() == "connected"
            return
        }
        let raw = (try? [String: FlexibleValue](from: decoder)) ?? [:]
        loggedIn = Self.flag(raw["logged_in"], raw["loggedIn"])
        source = raw["source"]?.string
        sourceLabel = Self.text(raw["source_label"], raw["sourceLabel"])
        tokenPreview = Self.text(raw["token_preview"], raw["tokenPreview"])
        freeTier = Self.flag(raw["free_tier"], raw["freeTier"])
        accountTier = Self.text(raw["account_tier"], raw["accountTier"])
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(loggedIn, forKey: .loggedIn)
        try container.encodeIfPresent(source, forKey: .source)
        try container.encodeIfPresent(sourceLabel, forKey: .sourceLabel)
        try container.encodeIfPresent(tokenPreview, forKey: .tokenPreview)
        try container.encodeIfPresent(freeTier, forKey: .freeTier)
        try container.encodeIfPresent(accountTier, forKey: .accountTier)
        try container.encodeIfPresent(legacyState, forKey: .legacyState)
    }

    private enum CodingKeys: String, CodingKey {
        case loggedIn
        case source
        case sourceLabel
        case tokenPreview
        case freeTier
        case accountTier
        case legacyState
    }

    private static func text(_ values: FlexibleValue?...) -> String? {
        for value in values {
            if let text = value?.string, !text.isEmpty { return text }
        }
        return nil
    }

    private static func flag(_ values: FlexibleValue?...) -> Bool? {
        for value in values {
            if let flag = value?.bool { return flag }
            if let number = value?.number { return number != 0 }
            if let text = value?.string {
                switch text.lowercased() {
                case "1", "true", "yes", "connected": return true
                case "0", "false", "no": return false
                default: continue
                }
            }
        }
        return nil
    }
}

/// `POST /api/providers/oauth/{id}/start`.
struct OAuthStartResponse: Codable, Hashable {
    var flow: String?
    var sessionId: String?
    var authUrl: String?
    var userCode: String?
    var verificationUrl: String?
    var expiresIn: Int?
    var pollInterval: Int?

    var isDeviceCode: Bool { (flow ?? "").lowercased() == "device_code" }
}

/// `POST /api/providers/oauth/{id}/submit`.
struct OAuthSubmitResponse: Codable, Hashable {
    var ok: Bool?
    var status: String?
    var accountEmail: String?
    var message: String?
}

/// `GET /api/providers/oauth/{id}/poll/{sessionId}`.
struct OAuthPollResponse: Codable, Hashable {
    var sessionId: String?
    var status: String?
    var accountEmail: String?
    var errorMessage: String?
    var model: String?
    var reason: String?
    var retryable: Bool?
    /// The free tier's handoff, when the sign-in started one.
    var handoffStatus: NousHandoffStatus?

    var isPending: Bool { (status ?? "").lowercased() == "pending" }
    var isApproved: Bool { (status ?? "").lowercased() == "approved" }
}

/// `POST /api/providers/validate`.
struct ProviderValidationResponse: Codable, Hashable {
    var ok: Bool?
    var reachable: Bool?
    var message: String?
    var models: [String]?
    var resolvedBaseUrl: String?
}

// MARK: - Ops

/// `POST /api/ops/*` — every one of them spawns a background action.
struct SettingsActionResponse: Codable, Hashable {
    var name: String?
    var ok: Bool?
    var pid: Int?
    var actionId: String?
    var alreadyRunning: Bool?
    var archive: String?
    var error: String?
}

/// `GET /api/actions/{name}/status`.
struct SettingsActionStatus: Codable, Hashable {
    var name: String?
    var running: Bool?
    var exitCode: Int?
    var pid: Int?
    var lines: [String]?
    var receipt: FlexibleValue?
}

/// `GET /api/hermes/update/check`.
struct HermesUpdateCheck: Codable, Hashable {
    /// The commits the gateway is behind. A source install reports its code
    /// SHA only here, so the About screen reads it from this list.
    struct Commit: Codable, Hashable {
        var sha: String?
        var summary: String?
        var author: String?
        var at: Date?
    }

    var currentVersion: String?
    var behind: Int?
    var updateAvailable: Bool?
    var canApply: Bool?
    var installMethod: String?
    var updateCommand: String?
    var message: String?
    var channel: String?
    var branch: String?
    var sourceVersion: String?
    var rollbackTo: String?
    var held: Bool?
    var commits: [Commit]?
}

// MARK: - Web access

/// `POST /api/webapp-access/start` and `stop`.
struct WebAccessChange: Codable, Hashable {
    /// The served web app's own state. The gateway nests it under `gateway`;
    /// the flat `gatewayState` below is what older builds sent.
    struct Gateway: Codable, Hashable {
        var state: String?
        var url: String?
        var reason: String?
    }

    var enabled: Bool?
    var gateway: Gateway?
    var gatewayState: String?
    var gatewayUrl: String?
    var lanAddress: String?
    var publicUrl: String?
    var port: Int?
    var mode: String?
    var nousSignedIn: Bool?
    var restartStarted: Bool?
    var restartBusy: Bool?
    var restartError: String?
    /// The restart the gateway was asked for. The status echoes it so the
    /// caller can tell its own restart from another one.
    var restartPid: Int?
    /// The newest restart that exited without replacing the gateway.
    struct RestartFailure: Codable, Hashable {
        var exitCode: Int?
        var pid: Int?
        var reason: String?
    }
    var restartFailure: RestartFailure?

    /// The state the gateway actually reports, whichever shape it sent.
    var resolvedState: String? { gateway?.state ?? gatewayState }
    /// The address the web app is served at, whichever shape it sent.
    var resolvedUrl: String? { gateway?.url ?? gatewayUrl }
}

// MARK: - Model catalog

/// The model catalog row with the plan fields the shared
/// `ModelOptionProvider` does not carry. The billing screen reads them, and
/// only them, to describe the current plan.
struct SettingsModelProvider: Codable, Identifiable, Hashable {
    struct PlanUsage: Codable, Hashable {
        struct Gauge: Codable, Hashable {
            var label: String?
            var leftFraction: Double?
            var style: String?
            var title: String?
            var scope: String?
        }

        var kind: String?
        var plan: String?
        var gauges: [Gauge]?
        var pausedReason: String?
    }

    var slug: String
    var name: String?
    var models: [String]?
    var totalModels: Int?
    var isCurrent: Bool?
    var source: String?
    var authType: String?
    var authenticated: Bool?
    var keyEnv: String?
    var warning: String?
    var featuredModels: [String]?
    var freeTier: Bool?
    var freeTierPending: Bool?
    var freeTierRow: Bool?
    var planUsage: PlanUsage?
    var unavailableModels: [String]?

    var id: String { slug }
    var displayName: String { name ?? slug }
}

/// `GET /api/model/auxiliary`.
struct SettingsAuxiliaryModels: Codable, Hashable {
    struct Main: Codable, Hashable {
        var model: String?
        var provider: String?
    }

    struct Task: Codable, Identifiable, Hashable {
        var task: String
        var provider: String?
        var model: String?
        var baseUrl: String?
        var reasoningEffort: String?
        var label: String?
        var hint: String?
        var plugin: String?
        var inheritFrom: String?

        var id: String { task }
    }

    var main: Main?
    var tasks: [Task]?
}
