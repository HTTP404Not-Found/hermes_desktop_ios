import Foundation

/// The profile every request is scoped to.
///
/// The phone talks to one gateway and names the profile on every request
/// (`?profile=`, the way the desktop scopes its calls). The profile is a
/// global switch — the desktop's profile switcher moves the whole sidebar —
/// so it lives in a shared slot the way the session bearer does
/// (Core/Auth/HermesAuth.swift, `HermesCredential`): every screen builds its
/// own client, and a client that carried its own copy of the profile would
/// keep reading the previous one after the switch.
actor HermesProfile {
    static let shared = HermesProfile()

    private var name: String?

    /// Point every client at a profile; an empty name means the gateway's own
    /// default scope.
    func set(_ value: String?) {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = trimmed.isEmpty ? nil : trimmed
    }

    func current() -> String? { name }
}
