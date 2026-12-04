import Foundation
import SafariServices
import SwiftUI

// MARK: - Gateway JSON-RPC

/// The gateway's JSON-RPC door, as the marketplace screens need it.
///
/// Connectors and plugins have no REST twin: the desktop drives them over the
/// gateway socket (`connectors.list`, `plugins.manage`). The shared socket
/// speaks `HermesValue`; everything here is `Codable`, so one conversion sits
/// between the two.
enum MarketplaceRPC {

    /// The owner the connector verbs address: the account, not a session.
    static let accountOwner = HermesValue.object(["type": .string("account")])

    static func decode<T: Decodable>(_ value: HermesValue, as type: T.Type) throws -> T {
        let object = jsonObject(value)
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object)
        else {
            throw HermesError.decoding("gateway 回應不是有效的 JSON")
        }
        do {
            return try HermesCoding.decoder.decode(T.self, from: data)
        } catch {
            throw HermesError.decoding(String(describing: error))
        }
    }

    static func jsonObject(_ value: HermesValue) -> Any {
        switch value {
        case .string(let v): return v
        case .number(let v): return v
        case .bool(let v): return v
        case .array(let v): return v.map { jsonObject($0) }
        case .object(let v): return v.mapValues { jsonObject($0) }
        case .null: return NSNull()
        }
    }

    /// The wording for a gateway refusal. A JSON-RPC "method not found" means
    /// the backend predates the contract, and the phone has to say that out
    /// loud instead of showing a generic failure.
    static func describe(_ error: Error, feature: String) -> String {
        guard let hermesError = error as? HermesError else {
            return error.localizedDescription
        }
        if case .server(let status, let body) = hermesError {
            if status == -32601 || body.localizedCaseInsensitiveContains("method not found") {
                let detail = body.trimmingCharacters(in: .whitespacesAndNewlines)
                return "這個後端版本不提供\(feature)\(detail.isEmpty ? "" : "（\(detail)）")。"
            }
        }
        return hermesError.errorDescription ?? "未知錯誤"
    }
}

// MARK: - Gateway socket

/// The one gateway socket the marketplace screens share.
///
/// The desktop keeps a single socket for the whole app; a phone that opened
/// one per screen would spend a connection per tab. The screens configure it
/// with the same settings, so the last writer wins and the credential change
/// re-dials.
actor MarketplaceGateway {
    static let shared = MarketplaceGateway()

    private let socket = HermesGatewaySocket()
    private var baseURL: URL?
    private var token: String?

    func configure(baseURL: URL?, token: String?) async {
        guard self.baseURL != baseURL || self.token != token else { return }
        self.baseURL = baseURL
        self.token = token
        // The socket keeps the credential it dialled with; a new one has to
        // re-dial rather than keep the old session.
        await socket.disconnect()
        await socket.configure(baseURL: baseURL, token: token)
    }

    func call<T: Decodable>(
        _ method: String,
        _ params: [String: HermesValue],
        as type: T.Type
    ) async throws -> T {
        let value = try await socket.call(method, params: params)
        return try MarketplaceRPC.decode(value, as: type)
    }
}

// MARK: - Browser

/// The consent screen, hosted in a sheet.
///
/// The desktop opens the provider's sign-in page in the system browser and
/// watches the operation settle. A phone keeps the same shape: the sheet hosts
/// the page, and the store re-reads the connector once the sheet closes.
struct MarketplaceSafariView: UIViewControllerRepresentable {
    var url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

/// Only web pages open in the sheet. A `hermes://` deep link or anything else
/// the gateway hands over stays out of the browser.
enum MarketplaceLink {
    static func webURL(from raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        guard scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

// MARK: - Naming

enum MarketplaceNaming {
    /// The desktop's `connectorTitle`: a slug reads as words.
    static func connectorTitle(_ slug: String) -> String {
        slug
            .replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map { word -> String in
                let capitalized = word.prefix(1).uppercased() + word.dropFirst()
                return capitalized == "Mcp" ? "MCP" : capitalized
            }
            .joined(separator: " ")
    }

    /// The catalogue's display form: a domain stays verbatim, a slug reads as
    /// words.
    static func catalogLabel(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        if value.contains(".") { return value }
        return value
            .replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
