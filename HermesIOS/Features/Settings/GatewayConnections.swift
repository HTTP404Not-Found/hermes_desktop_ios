import Foundation
import Observation

/// One saved gateway the phone can dial.
///
/// The desktop keeps its gateway list behind a registry service
/// (`DesktopRegistryConnection`, apps/desktop/src/app/chat/sidebar/
/// connection-switcher.tsx); a phone has no such service, so the list lives on
/// the device: a name, an address, and an optional API key. Keys go to the
/// Keychain under accounts this file owns — AppSettings.apiKey (account
/// `hermes.apiKey`) stays the live working copy the connection screen writes.
struct GatewayConnection: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var serverURL: String
    /// Keychain account holding this connection's key; nil while no key is set.
    var keyAccount: String?
    var createdAt: TimeInterval
    var lastUsedAt: TimeInterval?
}

/// The device-local gateway list and the entry last switched to.
///
/// AppSettings stays the source of truth for the live connection; this
/// registry is a saved list plus quick switching. `apply(_:settings:)` writes
/// an entry into AppSettings and the caller reconnects the store — exactly
/// what the connection screen's "重新連線" button already does.
@Observable
final class GatewayConnectionRegistry {
    static let shared = GatewayConnectionRegistry()

    private static let listKey = "hermes.gw.connections"
    private static let activeKey = "hermes.gw.activeId"
    /// The account the single-connection screen uses for its live key.
    private static let legacyKeyAccount = "hermes.apiKey"

    private(set) var connections: [GatewayConnection] = []
    private(set) var activeID: String?
    private var loaded = false

    private init() {}

    var activeConnection: GatewayConnection? {
        guard let activeID else { return nil }
        return connections.first { $0.id == activeID }
    }

    /// Load the saved list; the first time, seed it from whatever the
    /// connection screen already holds so an existing setup keeps working.
    func load(settings: AppSettings) {
        guard !loaded else { return }
        loaded = true
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.listKey),
           let stored = try? HermesCoding.decoder.decode([GatewayConnection].self, from: data) {
            connections = stored
            activeID = defaults.string(forKey: Self.activeKey)
            // Drop a stale pointer instead of showing nothing as active.
            if activeID != nil, !connections.contains(where: { $0.id == activeID }) {
                activeID = nil
            }
        }
        guard connections.isEmpty,
              !settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let id = UUID().uuidString
        var seed = GatewayConnection(
            id: id,
            name: "目前閘道器",
            serverURL: settings.serverURL,
            keyAccount: nil,
            createdAt: Date().timeIntervalSince1970,
            lastUsedAt: nil
        )
        // Copy the live key into the seed's own account once; from here the
        // registry owns per-connection keys and only seeds from the legacy
        // account this one time.
        let liveKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveKey.isEmpty {
            let account = keyAccount(for: id)
            KeychainStore.shared.set(liveKey, for: account)
            seed.keyAccount = account
        }
        connections = [seed]
        activeID = seed.id
        persist()
    }

    func connection(id: String) -> GatewayConnection? {
        connections.first { $0.id == id }
    }

    /// Write the entry into AppSettings; the caller reconnects. Returns false
    /// when the entry has no usable address.
    @discardableResult
    func apply(_ connection: GatewayConnection, settings: AppSettings) -> Bool {
        let url = connection.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return false }
        settings.serverURL = url
        settings.apiKey = connection.keyAccount.flatMap { KeychainStore.shared.get($0) } ?? ""
        if let index = connections.firstIndex(where: { $0.id == connection.id }) {
            connections[index].lastUsedAt = Date().timeIntervalSince1970
            activeID = connection.id
            persist()
        }
        return true
    }

    /// After a hand edit on the connection screen: point the checkmark at the
    /// entry whose address now matches (clearing it when none does) and keep
    /// that entry's stored key equal to the live one.
    func syncActive(with settings: AppSettings) {
        let url = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        guard let match = connections.first(where: {
            $0.serverURL.trimmingCharacters(in: .whitespacesAndNewlines) == url
        }) else {
            activeID = nil
            persist()
            return
        }
        guard let index = connections.firstIndex(where: { $0.id == match.id }) else { return }
        connections[index].lastUsedAt = Date().timeIntervalSince1970
        let liveKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let account = connections[index].keyAccount {
            if liveKey.isEmpty {
                KeychainStore.shared.remove(account)
                connections[index].keyAccount = nil
            } else if KeychainStore.shared.get(account) != liveKey {
                KeychainStore.shared.set(liveKey, for: account)
            }
        } else if !liveKey.isEmpty {
            let account = keyAccount(for: match.id)
            KeychainStore.shared.set(liveKey, for: account)
            connections[index].keyAccount = account
        }
        activeID = match.id
        persist()
    }

    @discardableResult
    func add(name: String, serverURL: String, apiKey: String) -> GatewayConnection? {
        let url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        let id = UUID().uuidString
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var connection = GatewayConnection(
            id: id,
            name: displayName(name, serverURL: url),
            serverURL: url,
            keyAccount: nil,
            createdAt: Date().timeIntervalSince1970,
            lastUsedAt: nil
        )
        if !key.isEmpty {
            let account = keyAccount(for: id)
            KeychainStore.shared.set(key, for: account)
            connection.keyAccount = account
        }
        connections.append(connection)
        persist()
        return connection
    }

    func update(id: String, name: String, serverURL: String, apiKey: String) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        let url = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        var connection = connections[index]
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let account = connection.keyAccount {
            if key.isEmpty {
                KeychainStore.shared.remove(account)
                connection.keyAccount = nil
            } else {
                KeychainStore.shared.set(key, for: account)
            }
        } else if !key.isEmpty {
            let account = keyAccount(for: id)
            KeychainStore.shared.set(key, for: account)
            connection.keyAccount = account
        }
        connection.name = displayName(name, serverURL: url)
        connection.serverURL = url
        connections[index] = connection
        persist()
    }

    /// Drop an entry and the key it owned. Removing the active entry does not
    /// touch the live connection; AppSettings keeps whatever is applied until
    /// the next switch.
    func remove(id: String) {
        guard let index = connections.firstIndex(where: { $0.id == id }) else { return }
        let connection = connections.remove(at: index)
        if let account = connection.keyAccount {
            KeychainStore.shared.remove(account)
        }
        if activeID == id {
            activeID = nil
        }
        persist()
    }

    func keyAccount(for id: String) -> String {
        "hermes.gw.conn.\(id)"
    }

    private func displayName(_ name: String, serverURL: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return URL(string: serverURL)?.host ?? serverURL
    }

    private func persist() {
        let defaults = UserDefaults.standard
        if let data = try? HermesCoding.encoder.encode(connections) {
            defaults.set(data, forKey: Self.listKey)
        }
        defaults.set(activeID, forKey: Self.activeKey)
    }
}
