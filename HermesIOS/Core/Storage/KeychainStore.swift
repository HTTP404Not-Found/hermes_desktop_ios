import Foundation
import Security

/// Minimal Keychain wrapper for the Hermes API key — the one value that must
/// never touch UserDefaults.
final class KeychainStore {
    static let shared = KeychainStore()

    private let service = "ai.nous.hermes.ios"

    private init() {}

    /// Whether the last write had to fall back to the file store because the
    /// Keychain refused it.
    private(set) var isUsingFallback = false

    func set(_ value: String, for account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            remove(account)
            return
        }
        guard let data = trimmed.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)

        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)

        // A re-signed build (Sideloadly, a free Apple ID) often has no
        // `keychain-access-groups` entitlement, so every write fails with
        // errSecMissingEntitlement. Losing the token there means signing in on
        // every launch, so the value goes to an app-protected file instead.
        if status == errSecSuccess {
            isUsingFallback = false
            removeFallback(account)
        } else {
            isUsingFallback = true
            writeFallback(trimmed, account: account)
        }
    }

    func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let data = item as? Data,
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        return readFallback(account)
    }

    func remove(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        removeFallback(account)
    }

    // MARK: - Fallback

    /// The fallback lives in Application Support, excluded from backups and
    /// protected by the device passcode, so it is not a weaker copy in a shared
    /// container — just one the sandbox owns.
    private func fallbackURL(_ account: String) -> URL? {
        let manager = FileManager.default
        guard let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let bundle = Bundle.main.bundleIdentifier
        else { return nil }
        let directory = base.appendingPathComponent(bundle, isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(account).secret")
    }

    private func writeFallback(_ value: String, account: String) {
        guard let url = fallbackURL(account), let data = value.data(using: .utf8) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var resource = URLResourceValues()
        resource.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(resource)
    }

    private func readFallback(_ account: String) -> String? {
        guard let url = fallbackURL(account), let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func removeFallback(_ account: String) {
        guard let url = fallbackURL(account) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
