import Foundation

/// The gateway does not have the route the phone asked for.
///
/// The desktop answers the same situation with
/// `UnsupportedProfileExportRouteError` and classifies it inside the export
/// flow (`lib/browser-profile.ts`, `store/profile-share.ts`). The phone does
/// the same and never probes for the route ahead of time: a probe cannot tell
/// "this gateway does not serve it" from "something else answered", and
/// guessing wrong would hide a control that still works.
enum ProfileArchiveError: LocalizedError {
    case unsupportedRoute(path: String)

    var errorDescription: String? {
        switch self {
        case .unsupportedRoute(let path):
            return "這個閘道器沒有提供設定檔封存的端點（\(path)）。"
        }
    }
}

/// The profile archive transport.
///
/// The desktop exports a profile to a shareable archive
/// (apps/desktop/src/api/profiles.ts, `exportProfileArchive` /
/// `importProfileArchive`, and the browser download in
/// `lib/browser-profile.ts`). The archive lives on the gateway's own
/// filesystem, so the phone needs two things the shared client does not give:
///
/// - a longer timeout — packing a profile can take minutes, and the shared
///   client waits 30 seconds for the first byte;
/// - a multipart upload — a file chosen on the phone has to reach the
///   gateway before the gateway can import it, and that is what
///   `POST /api/chat/file-upload` is for ("the client never chooses a server
///   path", hermes_cli/web_routers/uploads.py).
actor ProfileArchiveREST {
    static let shared = ProfileArchiveREST()

    private let session: URLSession
    private var baseURL: URL?
    private var apiKey: String?

    init() {
        let config = URLSessionConfiguration.default
        // Packing a profile runs the whole export; the desktop gives it the
        // same generous budget it gives a cold start.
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

    // MARK: Archive

    /// Pack a profile into an archive on the gateway's filesystem.
    ///
    /// The answer is the archive's path there, which is what the import call
    /// and the download call both address.
    func exportArchive(name: String) async throws -> String {
        struct Response: Decodable { var ok: Bool?; var archive: String? }
        let response: Response = try await post(
            "/api/profiles/\(name.pathEscaped)/export",
            body: ["extra_files": .object([:]), "output": .string("")]
        )
        guard let archive = response.archive, !archive.isEmpty else {
            throw HermesError.decoding("閘道器沒有回報封存路徑")
        }
        return archive
    }

    /// The archive's bytes, the way the browser downloads them.
    ///
    /// The gateway answers with a gzip file, not JSON, so this cannot go
    /// through the shared decoder.
    func downloadArchive(name: String) async throws -> Data {
        try await postRaw(
            "/api/profiles/\(name.pathEscaped)/export/download",
            body: ["extra_files": .object([:])]
        )
    }

    /// Unpack an archive the gateway can already read.
    ///
    /// The path is the gateway's own — either one the export just produced or
    /// one the upload call returned.
    func importArchive(archive: String, name: String? = nil) async throws -> String {
        struct Response: Decodable { var ok: Bool?; var name: String?; var path: String? }
        var body: [String: HermesValue] = ["archive": .string(archive)]
        if let name, !name.isEmpty {
            body["name"] = .string(name)
        }
        let response: Response = try await post("/api/profiles/import", body: body)
        guard let imported = response.name, !imported.isEmpty else {
            throw HermesError.decoding("閘道器沒有回報匯入後的名稱")
        }
        return imported
    }

    /// Hand a file chosen on the phone to the gateway.
    ///
    /// The gateway stages it under the active profile and answers with the
    /// path it wrote to — the client never chooses a server path.
    func uploadArchive(data: Data, filename: String) async throws -> String {
        let boundary = "hermes-ios-\(UUID().uuidString)"
        var request = URLRequest(url: try endpoint("/api/chat/file-upload"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue(filename, forHTTPHeaderField: "X-Filename")
        await applyAuth(to: &request)

        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/gzip\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body

        let (answer, response) = try await session.data(for: request)
        try validate(response: response, data: answer, path: "/api/chat/file-upload")
        struct Response: Decodable { var ok: Bool?; var path: String?; var size: Int? }
        let decoded = try HermesCoding.decoder.decode(Response.self, from: answer)
        guard let path = decoded.path, !path.isEmpty else {
            throw HermesError.decoding("閘道器沒有回報上傳後的路徑")
        }
        return path
    }

    /// The command that installs this profile on another machine.
    func setupCommand(name: String) async throws -> String {
        struct Response: Decodable { var command: String?; var profile: String? }
        let response: Response = try await get("/api/profiles/\(name.pathEscaped)/setup-command")
        return response.command ?? ""
    }

    // MARK: Transport

    private func endpoint(_ path: String) throws -> URL {
        guard let baseURL else { throw HermesError.notConfigured }
        return baseURL.appendingPathComponent(path)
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

    private func validate(response: URLResponse, data: Data, path: String) throws {
        guard let http = response as? HTTPURLResponse else { return }
        // A gateway that does not have the route answers with the
        // dashboard's HTML where the API should be — the shape the desktop
        // reads as "this gateway cannot do it" (`lib/browser-profile.ts`).
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.hasPrefix("text/html") {
            throw ProfileArchiveError.unsupportedRoute(path: path)
        }
        guard (200..<300).contains(http.statusCode) else {
            if Self.isUnsupportedStatus(status: http.statusCode, body: data) {
                throw ProfileArchiveError.unsupportedRoute(path: path)
            }
            throw HermesError.server(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Whether the status says "this route is not here" rather than "this
    /// call failed".
    ///
    /// The desktop's rule (`store/profile-share.ts`): a 405 is a route that
    /// exists but refuses the method, and a 404 counts only when it carries
    /// nothing profile-specific — the gateway's own answer for a route it
    /// does not serve is `{"detail": "Not Found"}`
    /// (`hermes_cli/web_server_surface.py`).
    static func isUnsupportedStatus(status: Int, body: Data) -> Bool {
        if status == 405 { return true }
        guard status == 404 else { return false }
        guard let parsed = try? JSONSerialization.jsonObject(with: body) else {
            // Not JSON at all: the route did not answer with its own error.
            return true
        }
        guard let object = parsed as? [String: Any] else { return true }
        guard let detail = object["detail"] as? String else { return false }
        return detail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "not found"
    }

    private func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        var request = URLRequest(url: try endpoint(path))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The gate checks the bearer first and never falls back to the
        // session-token header, so a GET with neither is a bare 401.
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data, path: path)
        return try HermesCoding.decoder.decode(type, from: data)
    }

    private func post<T: Decodable>(
        _ path: String,
        body: [String: HermesValue]
    ) async throws -> T {
        var request = URLRequest(url: try endpoint(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try HermesCoding.encoder.encode(HermesValue.object(body))
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data, path: path)
        return try HermesCoding.decoder.decode(T.self, from: data)
    }

    /// A POST that answers with bytes rather than JSON.
    private func postRaw(_ path: String, body: [String: HermesValue]) async throws -> Data {
        var request = URLRequest(url: try endpoint(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/gzip", forHTTPHeaderField: "Accept")
        request.httpBody = try HermesCoding.encoder.encode(HermesValue.object(body))
        await applyAuth(to: &request)
        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data, path: path)
        return data
    }
}
