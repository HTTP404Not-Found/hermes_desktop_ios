// Decode the gateway's vault answers with the app's own models.
//
// The phone reads the credential vault over the gateway's JSON-RPC door
// (tui_gateway/methods_vault.py): vault.list answers {"items": [...]} whose
// keys are the gateway's snake_case ones — created_at, identifier_type,
// has_otp, display_name — and the app's decoder has to reach the models'
// camelCase properties through its snake-case conversion. Keys the model does
// not declare (allowed_origins, manager backends only) must be ignored, and
// keys the gateway omits (identifier, has_otp on non-login items) must stay
// nil instead of failing the decode.
//
//     swiftc -o probe scripts/probe-vault-decode.swift \
//         HermesIOS/Core/Models/HermesModels.swift \
//         HermesIOS/Features/Settings/VaultModels.swift
//     ./probe build/vault-items.json build/vault-sources.json
//
// The fixtures are hand-built from the handlers' contracts: VaultItemMeta.
// to_dict (agent/vault_store.py:221) and the vault.sources row shape
// (methods_vault.py). The gateway's own behaviour is not probed here — only
// that the real models read the real wire shape.

import Foundation

/// The chat models' role (HermesChat.swift). The models file names it in one
/// computed property; this probe never reads it.
enum HermesRole: String, Codable, Sendable {
    case user, assistant, system, tool
}

/// The worktree model (GitWorktrees.swift). The tree's builder names it in one
/// parameter; this probe never reads it.
struct GitWorktree: Codable, Hashable, Identifiable {
    var path: String
    var branch: String?
    var isMain: Bool?
    var detached: Bool?
    var locked: Bool?

    var id: String { path }
}

extension SessionInfo {
    /// The project a conversation belongs to (HermesProjects.swift). The
    /// tree's grouping reads it; this probe never reads it.
    var projectKey: String? {
        guard let projectID, !projectID.isEmpty else { return nil }
        return projectID
    }
}

@main
struct VaultDecodeProbe {
    static func main() {
        var failures = 0
        guard CommandLine.arguments.count > 2,
              let itemsData = FileManager.default.contents(atPath: CommandLine.arguments[1]),
              let sourcesData = FileManager.default.contents(atPath: CommandLine.arguments[2]) else {
            print("FAIL: no payloads to read")
            print("failures: 1")
            exit(1)
        }

        // 1. The item list: created_at has to reach createdAt, the identifier
        //    metadata has to decode, and the undeclared allowed_origins key
        //    (manager backends only) has to be ignored without a failure.
        let list: VaultListResult
        do {
            list = try HermesCoding.decoder.decode(VaultListResult.self, from: itemsData)
        } catch {
            print("FAIL: the item list did not decode:", error)
            print("failures: 1")
            exit(1)
        }
        print("items ->", list.items.map { item in "\(item.id)/\(item.kind)" })
        if list.items.count != 3 {
            print("FAIL: the item count did not decode:", list.items.count)
            failures += 1
        }
        guard let login = list.items.first(where: { $0.id == "vault_a1b2c3d4e5f6" }) else {
            print("FAIL: the login item did not come back")
            print("failures: \(failures + 1)")
            exit(1)
        }
        if login.createdAt != "2026-12-12T12:00:00+00:00" {
            print("FAIL: created_at did not reach createdAt:", login.createdAt)
            failures += 1
        }
        if login.identifier != "user@example.com" || login.identifierType != "email" {
            print("FAIL: the identifier metadata did not decode:",
                  login.identifier ?? "", login.identifierType ?? "")
            failures += 1
        }
        if login.hasOtp != true {
            print("FAIL: has_otp did not reach hasOtp")
            failures += 1
        }
        if login.backend != "local" {
            print("FAIL: the backend name did not decode:", login.backend ?? "")
            failures += 1
        }
        if login.origin != "https://example.com" {
            print("FAIL: the origin did not decode:", login.origin ?? "")
            failures += 1
        }

        // 2. The minimal items: keys the gateway omits stay nil instead of
        //    failing the decode, and a manager-backed item carries its backend.
        guard let payment = list.items.first(where: { $0.kind == "payment" }) else {
            print("FAIL: the payment item did not come back")
            print("failures: \(failures + 1)")
            exit(1)
        }
        if payment.identifier != nil || payment.hasOtp != nil {
            print("FAIL: omitted keys came back as values")
            failures += 1
        }
        if !list.items.contains(where: { $0.kind == "address" && $0.backend == "bitwarden" }) {
            print("FAIL: the manager-backed item did not come back")
            failures += 1
        }

        // 3. The sources: display_name reaches displayName, and the three
        //    states the page shows (built-in, enabled+locked, disabled) read.
        let sources: VaultSourcesResult
        do {
            sources = try HermesCoding.decoder.decode(VaultSourcesResult.self, from: sourcesData)
        } catch {
            print("FAIL: the sources did not decode:", error)
            print("failures: 1")
            exit(1)
        }
        print("sources ->", sources.sources.map { source in
            "\(source.name)/enabled=\(source.enabled)/unlocked=\(source.unlocked)"
        })
        if sources.sources.count != 3 {
            print("FAIL: the source count did not decode:", sources.sources.count)
            failures += 1
        }
        guard let local = sources.sources.first(where: { $0.name == "local" }),
              let bitwarden = sources.sources.first(where: { $0.name == "bitwarden" }),
              let onePassword = sources.sources.first(where: { $0.name == "onepassword" }) else {
            print("FAIL: a source row did not come back")
            print("failures: \(failures + 1)")
            exit(1)
        }
        if local.displayName != "Hermes vault" || local.needsUnlock || !local.unlocked {
            print("FAIL: the built-in source did not decode:", local.displayName)
            failures += 1
        }
        if !bitwarden.enabled || bitwarden.unlocked || !bitwarden.installed {
            print("FAIL: the locked manager did not decode as enabled+locked")
            failures += 1
        }
        if onePassword.enabled || onePassword.installed {
            print("FAIL: the disabled manager did not decode as disabled+missing")
            failures += 1
        }

        print("failures:", failures)
        exit(failures == 0 ? 0 : 1)
    }
}
