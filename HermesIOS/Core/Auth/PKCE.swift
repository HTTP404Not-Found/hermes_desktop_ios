import CryptoKit
import Foundation

/// PKCE (RFC 7636) for the gateway's native-app sign-in.
///
/// The gateway is the authorization server to the app: it hands out a one-time
/// code bound to our S256 challenge, and only the matching verifier can redeem
/// it. The verifier never leaves the device.
enum PKCE {
    /// A fresh verifier: 32 random bytes, base64url without padding (43 chars).
    static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    /// `BASE64URL(SHA256(ASCII(verifier)))` without padding.
    static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    /// An opaque value echoed back on the redirect, so a stray callback is
    /// ignored instead of redeemed.
    static func makeState() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
}

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
