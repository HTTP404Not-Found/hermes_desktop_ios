import Foundation

/// `GET /api/providers/oauth/nous/handoff` — the free tier's handoff after
/// a Nous sign-in.
///
/// The call is a long poll: given the `updated_at` already on screen the
/// backend answers once that record changes, holding the request for up to
/// 25 seconds. The desktop allows 45 seconds for the answer
/// (apps/desktop/src/api/config.ts), which is more than the shared client's
/// 30-second budget, so this call has its own session.
actor NousHandoffREST {
    static let shared = NousHandoffREST()

    /// How long the backend may hold the request. The gateway caps it at 25
    /// seconds whatever it is asked for.
    static let waitSeconds = 25

    private let session: URLSession
    private var baseURL: URL?
    private var apiKey: String?
    private var profile: String?

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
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

    /// Read the handoff.
    ///
    /// `since` is the `updated_at` already on screen; the answer comes back
    /// as soon as that token changes. Without it the call is a plain read.
    func handoffStatus(since: String?) async throws -> NousHandoffStatus {
        var components = URLComponents(
            url: try endpoint("/api/providers/oauth/nous/handoff"),
            resolvingAgainstBaseURL: false
        )
        var items = [URLQueryItem(name: "wait", value: String(Self.waitSeconds))]
        if let since, !since.isEmpty {
            items.append(URLQueryItem(name: "since", value: since))
        }
        if let profile, !profile.isEmpty {
            items.append(URLQueryItem(name: "profile", value: profile))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw HermesError.transport("無法建立請求網址") }

        var request = URLRequest(url: url)
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return try HermesCoding.decoder.decode(NousHandoffStatus.self, from: data)
    }

    // MARK: Transport

    private func endpoint(_ path: String) throws -> URL {
        guard let baseURL else { throw HermesError.notConfigured }
        return baseURL.appendingPathComponent(path)
    }

    private func applyAuth(to request: inout URLRequest) async {
        if let bearer = await HermesCredential.shared.current(), !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            return
        }
        guard let apiKey, !apiKey.isEmpty else { return }
        request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesError.server(
                status: http.statusCode,
                body: String(data: data, encoding: .utf8) ?? ""
            )
        }
    }
}

/// The free tier's apps moving to the account that replaced it.
///
/// `lines` is the backend's own copy for this state — the same lines the
/// terminal prints — so it is shown as it is.
struct NousHandoffStatus: Codable, Hashable {
    /// idle, pending, retrying, claimed, gone or failed.
    var state: String?
    var lines: [String]?
    var accountEmail: String?
    var connectorsKind: String?
    var movedToolkits: [String]?
    var droppedToolkits: [String]?
    var probablyMoved: Bool?
    /// An opaque token, not a timestamp: it is compared as it is.
    var updatedAt: String?
    /// The server sends these two; the desktop's own type leaves them out.
    var error: String?
    var retryAfter: Int?

    /// Whether the move is still running.
    var isMoving: Bool {
        state == "pending" || state == "retrying"
    }
}
