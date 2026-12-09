import Foundation

// The parity endpoints that the shared client cannot serve well.
//
// They are extensions on HermesClient so they live beside the screens that
// use them, the way docs/ios-port-contract.md asks for; the one that needs a
// long timeout gets its own transport instead.
/// What the catalogue install answered.
struct MessagingCatalogInstallResult: Decodable, Hashable {
    var ok: Bool
    var error: String?
    var installCommand: String?
    var pluginName: String?
    var platforms: [String]?
    var warnings: [String]?
}

/// The state of a memory provider's OAuth connect.
struct MemoryProviderOAuthStatus: Decodable, Hashable {
    /// How the provider is authorised: an API key, OAuth, or neither.
    var auth: String?
    var connected: Bool?
    /// Why it failed, or what it is waiting for.
    var detail: String?
    /// Where the connect stands.
    var state: String?
}

extension HermesClient {

    /// The provider's own install hook, run after a toolset is added.
    ///
    /// The desktop runs it from the toolset's config panel
    /// (apps/desktop/src/app/settings/toolset-config-panel.tsx) and tails the
    /// action's log, because the hook takes minutes.
    func runToolsetPostSetup(name: String, key: String) async throws -> String? {
        struct Response: Decodable { var ok: Bool?; var name: String?; var pid: Int? }
        let response: Response = try await post(
            "/api/tools/toolsets/\(name.pathEscaped)/post-setup",
            body: ["key": .string(key)]
        )
        return response.name
    }

    /// Install a platform from the messaging catalogue.
    ///
    /// The catalogue install clones the plugin and resolves its dependencies,
    /// so the gateway takes minutes rather than seconds
    /// (apps/desktop/src/api/messaging.ts, CATALOG_INSTALL_TIMEOUT_MS). It
    /// needs the long-timeout transport, not the shared client's 30 seconds.
    func installMessagingCatalogPlatform(name: String) async throws -> MessagingCatalogInstallResult {
        try await MessagingCatalogREST.shared.install(name: name)
    }

    /// Start a memory provider's OAuth connect.
    ///
    /// The grant lands in the active profile's config; providers without an
    /// OAuth flow answer 404 (apps/desktop/src/api/system.ts).
    func startMemoryProviderOAuth(provider: String) async throws -> MemoryProviderOAuthStatus {
        try await post("/api/memory/providers/\(provider.pathEscaped)/oauth/start")
    }

    /// Where a memory provider's OAuth connect stands.
    func memoryProviderOAuthStatus(provider: String) async throws -> MemoryProviderOAuthStatus {
        try await get("/api/memory/providers/\(provider.pathEscaped)/oauth/status")
    }
}

/// The messaging catalogue install transport.
///
/// Installing a catalogue platform clones the plugin and resolves its Python
/// dependencies on the gateway, so the request takes minutes
/// (apps/desktop/src/api/messaging.ts, CATALOG_INSTALL_TIMEOUT_MS = 300_000).
/// The shared client waits 30 seconds for the first byte, so this needs its
/// own session.
actor MessagingCatalogREST {
    static let shared = MessagingCatalogREST()

    private let session: URLSession
    private var baseURL: URL?
    private var apiKey: String?

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 600
        // A wrong address must fail fast rather than park the request.
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        self.session = URLSession(configuration: config)
    }

    func configure(baseURL: URL?, apiKey: String?) {
        self.baseURL = baseURL
        self.apiKey = apiKey
    }

    /// Install a platform from the catalogue.
    func install(name: String) async throws -> MessagingCatalogInstallResult {
        guard let baseURL else { throw HermesError.notConfigured }
        var request = URLRequest(url: baseURL.appendingPathComponent("/api/messaging/catalog/\(name.pathEscaped)/install"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try HermesCoding.encoder.encode(HermesValue.object([:]))
        await applyAuth(to: &request)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HermesError.server(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return try HermesCoding.decoder.decode(MessagingCatalogInstallResult.self, from: data)
    }

    private func applyAuth(to request: inout URLRequest) async {
        // Either/or, never both: the gate checks a presented bearer first and
        // never falls back to the session-token header.
        if let bearer = await HermesCredential.shared.current(), !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            return
        }
        guard let apiKey, !apiKey.isEmpty else { return }
        request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
    }
}
