import Foundation

/// The vault's item and source metadata (the gateway's `vault.list` /
/// `vault.sources` answers; tui_gateway/methods_vault.py).
///
/// Metadata only, by contract: passwords and card fields never appear in any
/// response — the secret payload goes in through `vault.add` and stays in the
/// encrypted store. The wire keys are the gateway's snake_case ones
/// (`created_at`, `identifier_type`, `has_otp`, `display_name`); the app's
/// decoder converts them onto these camelCase properties.
struct VaultItemMeta: Codable, Identifiable, Equatable {
    var id: String
    var kind: String
    var label: String
    var origin: String?
    var createdAt: String
    var identifier: String?
    var identifierType: String?
    var backend: String?
    var hasOtp: Bool?
}

/// One login source as `vault.sources` reports it. The backend is
/// authoritative for enabled/unlocked; `local` is the built-in vault and
/// never needs an unlock.
struct VaultSourceMeta: Codable, Identifiable, Equatable {
    var name: String
    var displayName: String
    var enabled: Bool
    var needsUnlock: Bool
    var unlocked: Bool
    var installed: Bool

    var id: String { name }
}

/// The response envelopes of the vault methods. Each carries only what the
/// phone reads; anything else the gateway adds is ignored.
struct VaultListResult: Codable {
    var items: [VaultItemMeta]
}

struct VaultSourcesResult: Codable {
    var sources: [VaultSourceMeta]
}

struct VaultAddResult: Codable {
    var id: String
}

struct VaultRemoveResult: Codable {
    var removed: Bool
}

struct VaultSourceSetResult: Codable {
    var name: String
    var enabled: Bool
}

struct VaultUnlockResult: Codable {
    var name: String
    var unlocked: Bool
}

struct VaultLockResult: Codable {
    var locked: Bool
}
