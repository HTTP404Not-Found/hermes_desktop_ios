import Foundation

/// `GET /api/sessions/{id}/mutation-snapshot` — the precondition a session
/// write carries.
///
/// The gateway refuses an unfenced write outright: a rename, pin, archive,
/// read-mark or delete that arrives without `request_id` and
/// `expected_revision` is answered with 409 `mutation_identity_required`
/// (`hermes_cli/web_server_sessions.py`). The desktop reads this snapshot
/// first and carries what it read
/// (`apps/shared/src/session-http-mutations.ts`).
struct SessionMutationSnapshot: Codable, Hashable {
    var sessionID: String?
    /// Whether the session is there at all. A session that is not there has
    /// no write to fence.
    var exists: Bool?
    /// The revision the write must present. Zero for a session that does not
    /// exist — an absent anchor has revision zero by the owner's storage
    /// contract, not by the client guessing.
    var runtimeRevision: Int?
    /// Null when the session carries no generation; the identity then leaves
    /// the generation out entirely.
    var runtimeGeneration: Int?
    var projectID: String?
}
