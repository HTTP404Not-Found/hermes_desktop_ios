import Foundation

/// The working directory a new session starts in.
///
/// The desktop keeps this in its own host settings
/// (apps/desktop/src/store/session.ts, workspaceCwdKey) and ships it with
/// `session.create` as `cwd` + `cwd_explicit`; the phone has no host
/// filesystem, so the path is the gateway's, and it is remembered per
/// connection because two servers are two machines with different folders.
enum SessionWorkspace {
    private static let key = "hermes.session.workspaceCwd"

    /// The remembered directory for one connection.
    static func remembered(server: String?) -> String {
        UserDefaults.standard.string(forKey: scopedKey(server))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// Remember a directory; an empty path forgets it.
    static func remember(_ cwd: String, server: String?) {
        let defaults = UserDefaults.standard
        let trimmed = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped = scopedKey(server)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: scoped)
        } else {
            defaults.set(trimmed, forKey: scoped)
        }
    }

    private static func scopedKey(_ server: String?) -> String {
        let name = (server ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? key : "(key).(name)"
    }
}
