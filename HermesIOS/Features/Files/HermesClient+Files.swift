import Foundation

// MARK: - Gateway answers

/// One entry of a directory listing.
struct FSEntry: Decodable, Hashable {
    var name: String
    var path: String
    var isDirectory: Bool?
}

/// The gateway's answer to a directory read.
struct FSListResponse: Decodable {
    var entries: [FSEntry]?
    /// The errno-style slug the gateway reports for an unreadable folder.
    var error: String?
}

/// The gateway's answer to a text read.
struct FSReadTextResponse: Decodable {
    var text: String?
    var byteSize: Int?
    var language: String?
    var mimeType: String?
    var path: String?
    var truncated: Bool?
    var binary: Bool?
}

/// One changed file of a review scope.
struct GitReviewFile: Decodable, Hashable {
    var path: String
    var added: Int?
    var removed: Int?
    var status: String?
    var staged: Bool?
}

/// The gateway's answer to a review listing.
struct GitReviewListResponse: Decodable {
    var files: [GitReviewFile]?
    /// The base ref the scope diffed against; nil for the uncommitted scope.
    var base: String?
}

/// The metadata the gateway exposes for a workspace file.
struct RemoteFileMetadata: Hashable {
    var byteSize: Int?
    var modifiedAt: Date?
}

// MARK: - Workspace and review calls

extension HermesClient {
    /// Read one directory of the workspace.
    func fsList(path: String) async throws -> FSListResponse {
        try await get("/api/fs/list", query: [URLQueryItem(name: "path", value: path)])
    }

    /// Read a workspace file as text, with its size, language and mime type.
    func fsReadText(path: String, sessionID: String? = nil) async throws -> FSReadTextResponse {
        var query = [URLQueryItem(name: "path", value: path)]
        if let sessionID, !sessionID.isEmpty {
            query.append(URLQueryItem(name: "session_id", value: sessionID))
        }
        return try await get("/api/fs/read-text", query: query)
    }

    /// The gateway's download route answers a HEAD with `Last-Modified` and
    /// `Content-Length` — the only timestamp and size it exposes for a file.
    ///
    /// The client keeps its base URL and key private, so the caller passes the
    /// connection it configured the client with.
    func fsFileMetadata(baseURL: URL, apiKey: String?, path: String) async throws -> RemoteFileMetadata {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("/api/fs/download"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "path", value: path)]
        guard let url = components?.url else { throw HermesError.transport("無效的檔案網址") }

        var request = await Self.authorizedRequest(url: url, apiKey: apiKey)
        request.httpMethod = "HEAD"

        let (_, response) = try await HermesUncachedSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("無效的回應") }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, body: "")
        }

        var modifiedAt: Date?
        if let raw = http.value(forHTTPHeaderField: "Last-Modified") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            modifiedAt = formatter.date(from: raw)
        }

        var byteSize: Int?
        if http.expectedContentLength > 0 {
            byteSize = Int(http.expectedContentLength)
        }

        return RemoteFileMetadata(byteSize: byteSize, modifiedAt: modifiedAt)
    }

    /// The bytes of a workspace file, from the gateway's download route.
    ///
    /// `sessionID` is the stored session key: with it the gateway resolves the
    /// path against that session's own working directory, which is what maps a
    /// sandbox's `/workspace/...` onto the host.
    func fsDownload(baseURL: URL, apiKey: String?, path: String, sessionID: String?) async throws -> Data {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("/api/fs/download"),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "path", value: path)]
        if let sessionID, !sessionID.isEmpty {
            query.append(URLQueryItem(name: "session_id", value: sessionID))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw HermesError.transport("無效的檔案網址") }

        let request = await Self.authorizedRequest(url: url, apiKey: apiKey)
        let (data, response) = try await HermesUncachedSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("無效的回應") }
        guard (200..<300).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, body: "")
        }
        return data
    }

    /// The same file as a data URL, for the screens that render it inline.
    /// The route is capped at 16 MB; a larger file has to go through `fsDownload`.
    func fsReadDataURL(path: String, sessionID: String?) async throws -> Data {
        struct Response: Decodable { var dataUrl: String? }
        var query = [URLQueryItem(name: "path", value: path)]
        if let sessionID, !sessionID.isEmpty {
            query.append(URLQueryItem(name: "session_id", value: sessionID))
        }
        let response: Response = try await get("/api/fs/read-data-url", query: query)
        guard let url = response.dataUrl,
              let comma = url.firstIndex(of: ","),
              let data = Data(base64Encoded: String(url[url.index(after: comma)...]))
        else { throw HermesError.decoding("檔案內容不是 data URL") }
        return data
    }

    /// A request carrying the one credential the gate reads: the session
    /// bearer when there is one, the deployment token otherwise — never both.
    /// The gate reads a presented bearer and stops there, so sending both
    /// makes the deployment token unusable on these routes too.
    private static func authorizedRequest(url: URL, apiKey: String?) async -> URLRequest {
        var request = URLRequest(url: url)
        if let bearer = await HermesCredential.shared.current(), !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        } else if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Hermes-Session-Token")
        }
        return request
    }

    /// The changed files of a review scope.
    func gitReviewList(path: String, scope: String, base: String?) async throws -> GitReviewListResponse {
        var query = [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "scope", value: scope),
        ]
        if let base { query.append(URLQueryItem(name: "base", value: base)) }
        return try await get("/api/git/review/list", query: query)
    }

    /// The unified diff of one file inside a review scope.
    func gitReviewDiff(
        path: String,
        file: String,
        scope: String,
        base: String?,
        staged: Bool
    ) async throws -> String {
        struct DiffResponse: Decodable { var diff: String? }
        var query = [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "file", value: file),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "staged", value: staged ? "true" : "false"),
        ]
        if let base { query.append(URLQueryItem(name: "base", value: base)) }
        let response: DiffResponse = try await get("/api/git/review/diff", query: query)
        return response.diff ?? ""
    }

    /// Stage one changed file.
    func gitStageReviewFile(path: String, file: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post(
            "/api/git/review/stage",
            body: ["path": .string(path), "file": .string(file)]
        )
        _ = response
    }

    /// Unstage one changed file.
    func gitUnstageReviewFile(path: String, file: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post(
            "/api/git/review/unstage",
            body: ["path": .string(path), "file": .string(file)]
        )
        _ = response
    }

    /// Discard the working-tree changes of one file.
    func gitRevertReviewFile(path: String, file: String) async throws {
        struct Ok: Decodable { var ok: Bool? }
        let response: Ok = try await post(
            "/api/git/review/revert",
            body: ["path": .string(path), "file": .string(file)]
        )
        _ = response
    }
}
