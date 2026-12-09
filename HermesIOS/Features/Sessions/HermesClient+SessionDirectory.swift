import Foundation

// MARK: - The all-profile session list

/// `GET /api/profiles/sessions` — one list across every profile.
///
/// The desktop reads it for the sidebar, the archived view and the item index
/// (apps/desktop/src/api/sessions.ts, `listAllProfileSessions`). The phone's
/// own `/api/sessions` call only ever sees the ambient profile, so without
/// this a second profile's conversations are unreachable from the phone.
struct ProfileSessionsPage: Codable, Hashable {
    var limit: Int?
    var offset: Int?
    /// The sum over every profile.
    var total: Int?
    var sessions: [SessionInfo]?
    /// Per-profile conversation counts. The list's own total spans every
    /// profile, so a "load more" footer reads this one instead.
    var profileTotals: [String: Int]?
    /// Profiles that could not be read (a locked or damaged store).
    var errors: [SessionProfileError]?
    /// Profiles whose store is structurally damaged.
    var storage: [String: String]?
}

/// One profile that could not be read.
struct SessionProfileError: Codable, Hashable {
    var profile: String?
    var error: String?
}

// MARK: - Pull requests a session opened

/// A pull request a session opened, recovered from its transcript.
struct SessionPullRequest: Codable, Hashable {
    var number: Int?
    var url: String?
}

/// `POST /api/profiles/sessions/pull-requests`.
struct SessionPullRequestScan: Codable, Hashable {
    var pullRequests: [String: SessionPullRequest]?
    /// Every id that was looked at, so a miss is never asked for again.
    var scanned: [String]?
}

extension HermesClient {

    /// The unified list, across every profile.
    ///
    /// `profile` is "all" or a profile name; the gateway reads it as the
    /// scope of the whole list, not of one row.
    func allProfileSessions(
        limit: Int = 40,
        offset: Int = 0,
        minMessages: Int = 0,
        archived: String = "exclude",
        order: String = "recent",
        profile: String = "all",
        source: String? = nil,
        excludeSources: [String] = []
    ) async throws -> ProfileSessionsPage {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(max(0, offset))),
            URLQueryItem(name: "min_messages", value: String(max(0, minMessages))),
            URLQueryItem(name: "archived", value: archived),
            URLQueryItem(name: "order", value: order),
            URLQueryItem(name: "profile", value: profile),
        ]
        if let source, !source.isEmpty {
            query.append(URLQueryItem(name: "source", value: source))
        }
        if !excludeSources.isEmpty {
            query.append(
                URLQueryItem(name: "exclude_sources", value: excludeSources.joined(separator: ","))
            )
        }
        return try await get("/api/profiles/sessions", query: query)
    }

    /// The pull request a session opened, recovered from its transcript.
    ///
    /// Only a tool result whose whole output is a pull-request URL counts
    /// (the gateway's own rule): a URL inside prose is a session talking
    /// about a pull request, not opening one. The ids that were looked at
    /// come back too, so a miss is never asked for again.
    func sessionPullRequests(ids: [String]) async throws -> SessionPullRequestScan {
        try await post(
            "/api/profiles/sessions/pull-requests",
            body: ["ids": .array(ids.map { .string($0) })]
        )
    }
}
