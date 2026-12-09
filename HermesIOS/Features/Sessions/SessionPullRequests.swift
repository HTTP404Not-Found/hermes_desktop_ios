import Foundation
import Observation

/// The pull request a conversation opened, recovered from its transcript.
///
/// The desktop reads it from its own git facade first and falls back to the
/// transcript scan for the conversations whose recorded branch cannot answer
/// (apps/desktop/src/store/pull-requests.ts). A phone has no git facade, so
/// the transcript scan is the route: the gateway reads each conversation's
/// tool output for a pull-request URL
/// (apps/desktop/src/api/sessions.ts, `scanSessionPullRequests`).
@MainActor
@Observable
final class SessionPullRequestStore {
    /// The pull request each conversation opened.
    private(set) var pullRequests: [String: SessionPullRequest] = [:]
    private(set) var isScanning = false

    /// The branches a pull request is never asked about: asking about the
    /// trunk is how a stranger's branch gets badged onto a conversation
    /// (apps/desktop/src/store/pull-requests.ts, `TRUNK_BRANCHES`).
    private static let trunkBranches: Set<String> = ["dev", "develop", "main", "master", "trunk"]

    /// The conversations already looked at. A transcript does not grow a new
    /// pull request, so a miss is permanent and never asked for again.
    @ObservationIgnored private var scanned = Set<String>()

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        scanned = Set(UserDefaults.standard.stringArray(forKey: Self.scannedKey) ?? [])
    }

    /// Recover the pull request each conversation opened.
    func scan(_ sessions: [SessionInfo]) async {
        let candidates = sessions.filter { session in
            guard let root = session.gitRepoRoot, !root.isEmpty else { return false }
            let branch = (session.gitBranch ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !Self.trunkBranches.contains(branch) else { return false }
            return !scanned.contains(session.id)
        }
        guard !candidates.isEmpty else { return }
        isScanning = true
        defer { isScanning = false }
        do {
            let result = try await client.sessionPullRequests(ids: candidates.map(\.id))
            let done = result.scanned ?? []
            if !done.isEmpty {
                scanned.formUnion(done)
                UserDefaults.standard.set(Array(scanned), forKey: Self.scannedKey)
            }
            for (id, pullRequest) in result.pullRequests ?? [:] {
                pullRequests[id] = pullRequest
            }
        } catch {
            // A gateway without the route simply has no recovered pull
            // requests; the list carries on without them.
        }
    }

    /// The pull request a conversation opened, when it was recovered.
    func pullRequest(for sessionID: String) -> SessionPullRequest? {
        pullRequests[sessionID]
    }

    private static let scannedKey = "hermes.ios.prScannedSessions"
}
