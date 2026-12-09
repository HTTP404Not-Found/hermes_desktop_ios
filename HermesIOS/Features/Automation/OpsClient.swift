import Foundation

/// `POST /api/ops/debug-share` — the shareable diagnostics upload.
///
/// The desktop asks for consent before the upload and then waits for the
/// answer (120 seconds, apps/desktop/src/api/system.ts), so this call cannot
/// ride the shared client's 30-second budget: it gets its own session.
actor OpsREST {
    static let shared = OpsREST()

    private let session: URLSession
    private var baseURL: URL?
    private var apiKey: String?
    private var profile: String?

    init() {
        let config = URLSessionConfiguration.default
        // The upload is synchronous on the backend — it waits for the paste
        // service — and the desktop gives it two minutes.
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 180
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

    /// Upload the allowlisted summary.
    ///
    /// The body carries `consent: true` — the gateway refuses an upload that
    /// does not (`hermes_cli/web_routers/status.py`) — so this is only
    /// called after the reader agreed.
    func debugShare() async throws -> DebugShareResponse {
        var request = URLRequest(url: try endpoint("/api/ops/debug-share"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try HermesCoding.encoder.encode(
            HermesValue.object(["consent": .bool(true)])
        )
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        return try HermesCoding.decoder.decode(DebugShareResponse.self, from: data)
    }

    // MARK: Transport

    private func endpoint(_ path: String) throws -> URL {
        guard let baseURL else { throw HermesError.notConfigured }
        var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        )
        if let profile, !profile.isEmpty {
            components?.queryItems = [URLQueryItem(name: "profile", value: profile)]
        }
        guard let url = components?.url else { throw HermesError.transport("無法建立請求網址") }
        return url
    }

    private func applyAuth(to request: inout URLRequest) async {
        // Either/or, never both: the gate checks a presented bearer first and
        // never falls back to the session-token header, so sending both makes
        // every scoped call answer a bare 401.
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

/// The answer to a debug share.
///
/// The backend's `failures` is a list of "label: error" strings while the
/// desktop's own type calls it a map, so both shapes are read here.
struct DebugShareResponse: Decodable, Hashable {
    var ok: Bool?
    /// Label to paste URL.
    var urls: [String: String]?
    var failures: [String]?
    /// Always true for this route: the public summary carries no log text.
    var redacted: Bool?
    /// How long the paste lives. Paste.rs only — the fallback service keeps
    /// it public for a day and it cannot be deleted early.
    var autoDeleteSeconds: Int?

    private enum CodingKeys: String, CodingKey {
        case ok, urls, failures, redacted, autoDeleteSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok)
        urls = try c.decodeIfPresent([String: String].self, forKey: .urls)
        redacted = try c.decodeIfPresent(Bool.self, forKey: .redacted)
        autoDeleteSeconds = try c.decodeIfPresent(Int.self, forKey: .autoDeleteSeconds)
        if let list = try? c.decode([String].self, forKey: .failures) {
            failures = list
        } else if let map = try? c.decode([String: String].self, forKey: .failures) {
            failures = map.values.sorted()
        } else {
            failures = []
        }
    }
}
