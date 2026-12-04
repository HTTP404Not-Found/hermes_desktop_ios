import AuthenticationServices
import Foundation
import Observation
import UIKit

/// The gateway's native-app sign-in (RFC 8252 with PKCE).
///
/// A gateway exposed on the network (`auth_required: true`) hands out no static
/// token: the user signs in on the gateway's own login page and the app keeps
/// the resulting bearer tokens. The gateway only redirects back to a loopback
/// address, so `LoopbackCallbackServer` catches the code and
/// `POST /auth/native/token` turns it into tokens.
@MainActor
@Observable
final class HermesAuth {

    struct Tokens: Codable, Hashable {
        var accessToken: String
        var refreshToken: String?
        /// Epoch seconds; nil when the gateway did not say.
        var expiresAt: Double?
        var provider: String?
        var userID: String?

        var isFresh: Bool {
            guard let expiresAt else { return true }
            return Date().timeIntervalSince1970 < expiresAt - 30
        }
    }

    enum State: Equatable {
        case signedOut
        case signingIn
        case signedIn(provider: String?, userID: String?)
        case failed(String)
    }

    private(set) var state: State = .signedOut
    private(set) var tokens: Tokens?
    /// Why the last exchange or refresh was refused, as the gateway worded it.
    private(set) var lastFailureDetail: String?

    @ObservationIgnored private let keychain = KeychainStore.shared
    @ObservationIgnored private let callbackServer = LoopbackCallbackServer()
    @ObservationIgnored private var webSession: ASWebAuthenticationSession?
    @ObservationIgnored private var codeContinuation: CheckedContinuation<String, Error>?
    @ObservationIgnored private var contextProvider: WebAuthContext?

    private static let storageKey = "hermes.auth.tokens"

    init() {
        #if DEBUG
        // A test can hand the app a session it cannot obtain here: the native
        // sign-in ends in a system auth sheet, which no test can type into.
        // The environment carries the token set instead. Debug builds only —
        // a release build must take its session from the sign-in.
        if let injected = ProcessInfo.processInfo.environment["HERMES_AUTH_TOKENS"],
           let data = injected.data(using: .utf8),
           let seeded = try? JSONDecoder().decode(Tokens.self, from: data) {
            tokens = seeded
            state = .signedIn(provider: seeded.provider, userID: seeded.userID)
            return
        }
        // The simulator's keychain outlives one test run, so a test that needs
        // no session says so and starts from a clean store.
        if UserDefaults.standard.bool(forKey: "hermes.resetAuth") {
            keychain.remove(Self.storageKey)
        }
        #endif
        if let raw = keychain.get(Self.storageKey),
           let data = raw.data(using: .utf8),
           let stored = try? JSONDecoder().decode(Tokens.self, from: data) {
            tokens = stored
            state = .signedIn(provider: stored.provider, userID: stored.userID)
        }
    }

    var isSignedIn: Bool { tokens != nil }

    // MARK: - Sign in

    func signIn(baseURL: URL, provider: String = "basic") async throws {
        guard state != .signingIn else { return }
        state = .signingIn

        let verifier = PKCE.makeVerifier()
        let challenge = PKCE.challenge(for: verifier)
        let clientState = PKCE.makeState()

        let port: UInt16
        do {
            port = try await callbackServer.start(
                onCode: { _, _ in },
                onFailure: { _ in }
            )
        } catch {
            state = .failed(HermesStore.describe(error))
            throw error
        }

        let code: String = try await withCheckedThrowingContinuation { continuation in
            // Re-arm the handlers now that the port is known: the first
            // callback decides the outcome, so both must land on this attempt.
            codeContinuation = continuation
            callbackServer.setHandlers(
                onCode: { code, returnedState in
                    guard returnedState == nil || returnedState == clientState else { return }
                    self.codeContinuation = nil
                    continuation.resume(returning: code)
                },
                onFailure: { message in
                    self.codeContinuation = nil
                    continuation.resume(throwing: HermesError.transport(message))
                }
            )

            // The browser can come back without ever reaching the listener; the
            // button must not sit on "signing in" forever.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(300))
                guard let self, self.state == .signingIn else { return }
                self.callbackServer.stop()
                self.webSession?.cancel()
                self.webSession = nil
                self.failPendingCode("登入沒有完成：瀏覽器沒有把授權碼帶回來。")
            }

            guard var components = URLComponents(
                url: baseURL.appendingPathComponent("/auth/native/authorize"),
                resolvingAgainstBaseURL: false
            ) else {
                callbackServer.stop()
                continuation.resume(throwing: HermesError.transport("無法建立登入網址"))
                return
            }
            // The gateway sits behind proxies that treat a literal
            // `redirect_uri=http://127.0.0.1:…` in the query as an SSRF attempt
            // and answer 403. Values are percent-encoded here by hand because
            // URLComponents leaves `/` and `:` alone.
            let parameters: [(String, String)] = [
                ("provider", provider),
                ("code_challenge", challenge),
                ("code_challenge_method", "S256"),
                ("redirect_uri", "http://127.0.0.1:\(port)/callback"),
                ("state", clientState),
            ]
            components.percentEncodedQuery = parameters
                .map { "\($0)=\(Self.percentEncoded($1))" }
                .joined(separator: "&")
            guard let authorizeURL = components.url else {
                callbackServer.stop()
                continuation.resume(throwing: HermesError.transport("無法建立登入網址"))
                return
            }
            present(authorizeURL)
        }

        callbackServer.stop()
        webSession?.cancel()
        webSession = nil

        do {
            let exchanged = try await exchange(baseURL: baseURL, code: code, verifier: verifier)
            store(exchanged)
            state = .signedIn(provider: exchanged.provider, userID: exchanged.userID)
        } catch {
            state = .failed(HermesStore.describe(error))
            throw error
        }
    }

    /// End the pending wait, whichever side decided it is over.
    private func failPendingCode(_ message: String) {
        guard let continuation = codeContinuation else { return }
        codeContinuation = nil
        continuation.resume(throwing: HermesError.transport(message))
    }

    private func present(_ url: URL) {
        let context = WebAuthContext()
        contextProvider = context
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { [weak self] _, error in
            // Reaching here without a code means the sheet was dismissed: end
            // the wait now rather than letting the button spin.
            guard let self, error != nil else { return }
            Task { @MainActor in
                self.callbackServer.stop()
                self.failPendingCode("已取消登入。")
            }
        }
        session.presentationContextProvider = context
        // Keep the user's existing gateway cookie when there is one.
        session.prefersEphemeralWebBrowserSession = false
        webSession = session
        session.start()
    }

    /// RFC 3986 unreserved characters only, so a proxy sees no scheme or path
    /// separators in a query value.
    private static func percentEncoded(_ value: String) -> String {
        let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    // MARK: - Tokens

    /// The bearer to send, refreshed when it is about to expire.
    func accessToken(baseURL: URL) async -> String? {
        guard let tokens else { return nil }
        if tokens.isFresh { return tokens.accessToken }
        guard let refreshToken = tokens.refreshToken else { return tokens.accessToken }
        guard let renewed = try? await refresh(baseURL: baseURL, refreshToken: refreshToken, provider: tokens.provider) else {
            return tokens.accessToken
        }
        store(renewed)
        state = .signedIn(provider: renewed.provider, userID: renewed.userID)
        return renewed.accessToken
    }

    /// Renew the bearer without sending the user back to the login page.
    ///
    /// A scoped call answering 401 is the one moment a refresh is worth trying:
    /// the gateway may have rotated its secret or restarted since the sign-in.
    /// Failure is reported, never punished — the credential stays on the device
    /// until the user signs out themselves.
    func renew(baseURL: URL) async -> String? {
        guard let tokens, let refreshToken = tokens.refreshToken else { return nil }
        do {
            var renewed = try await refresh(
                baseURL: baseURL,
                refreshToken: refreshToken,
                provider: tokens.provider
            )
            // `_bearer_payload` carries no identity, so a rotation must not
            // erase what the sign-in established.
            renewed.provider = renewed.provider ?? tokens.provider
            renewed.userID = renewed.userID ?? tokens.userID
            store(renewed)
            state = .signedIn(provider: renewed.provider, userID: renewed.userID)
            lastFailureDetail = nil
            return renewed.accessToken
        } catch {
            // The desktop's own coordinator treats only a 401 here as a dead
            // refresh token — the credential is dropped and the user is asked
            // to sign in again. A 503 (identity provider unreachable) or a
            // timeout keeps it.
            if case .unauthorized = (error as? HermesError) {
                signOut()
            }
            lastFailureDetail = (error as? HermesError)?.localizedDescription
                ?? error.localizedDescription
            return nil
        }
    }

    /// A single-use ticket for the socket upgrade. The gateway never reads
    /// `Authorization` on an upgrade, and a ticket only lives 30 seconds, so it
    /// is minted immediately before each connect.
    func webSocketTicket(baseURL: URL) async throws -> String {
        guard let access = await accessToken(baseURL: baseURL) else {
            throw HermesError.unauthorized
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("/api/auth/ws-ticket"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await HermesUncachedSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw HermesError.unauthorized
        }
        struct Ticket: Decodable { var ticket: String? }
        guard let ticket = try? JSONDecoder().decode(Ticket.self, from: data).ticket, !ticket.isEmpty else {
            throw HermesError.decoding("閘道沒有回傳 socket 票證")
        }
        return ticket
    }

    func signOut() {
        keychain.remove(Self.storageKey)
        tokens = nil
        state = .signedOut
    }

    // MARK: - Transport

    private func exchange(baseURL: URL, code: String, verifier: String) async throws -> Tokens {
        try await postTokens(
            baseURL: baseURL,
            path: "/auth/native/token",
            body: ["code": code, "code_verifier": verifier]
        )
    }

    private func refresh(baseURL: URL, refreshToken: String, provider: String?) async throws -> Tokens {
        var body: [String: String] = ["refresh_token": refreshToken]
        if let provider { body["provider"] = provider }
        return try await postTokens(baseURL: baseURL, path: "/auth/native/refresh", body: body)
    }

    private func postTokens(baseURL: URL, path: String, body: [String: String]) async throws -> Tokens {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await HermesUncachedSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.transport("登入交換沒有回應")
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            lastFailureDetail = Self.bodyText(data)
            throw HermesError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            // A 400 here is the RFC 6749 reason (`invalid_grant`, a used code, a
            // verifier mismatch). Keeping the body is the difference between a
            // diagnosable sign-in and a bare "登入交換失敗".
            lastFailureDetail = Self.bodyText(data)
            throw HermesError.server(status: http.statusCode, body: Self.bodyText(data))
        }
        lastFailureDetail = nil
        return try Self.decodeTokens(data)
    }

    private static func bodyText(_ data: Data) -> String {
        let text = String(data: data, encoding: .utf8) ?? ""
        return String(text.prefix(400))
    }

    /// The gateway sends `expires_at` as epoch seconds, sometimes as a string.
    private static func decodeTokens(_ data: Data) throws -> Tokens {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = object["access_token"] as? String, !access.isEmpty
        else { throw HermesError.decoding("登入回應缺少存取權杖") }

        var expires: Double?
        if let number = object["expires_at"] as? Double {
            expires = number
        } else if let text = object["expires_at"] as? String {
            expires = Double(text) ?? HermesCoding.date(from: text)?.timeIntervalSince1970
        }

        return Tokens(
            accessToken: access,
            refreshToken: object["refresh_token"] as? String,
            expiresAt: expires,
            provider: object["provider"] as? String,
            userID: object["user_id"] as? String
        )
    }

    private func store(_ tokens: Tokens) {
        self.tokens = tokens
        guard let data = try? JSONEncoder().encode(tokens),
              let text = String(data: data, encoding: .utf8)
        else { return }
        keychain.set(text, for: Self.storageKey)
    }
}

/// `ASWebAuthenticationSession` needs a window to present from.
private final class WebAuthContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow }
            ?? scenes.flatMap(\.windows).first
        return window ?? ASPresentationAnchor()
    }
}

/// The bearer a gated deployment issued, shared with every client instance.
///
/// The tab shell points one `HermesClient` at the session bearer, but the
/// capability, settings and file screens build their own clients from
/// `settings.apiKey` — which is empty when the user signed in through the
/// browser. Those screens then asked a gated gateway with no credential at all
/// and got 401, which is why 技能 / MCP / 工具集 came back empty while the
/// screens sharing `HermesStore.client` worked.
actor HermesCredential {
    static let shared = HermesCredential()
    private var bearer: String?

    func set(_ value: String?) {
        bearer = value?.isEmpty == true ? nil : value
    }

    func current() -> String? { bearer }
}
