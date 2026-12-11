import Foundation
import Observation
import SwiftUI

// MARK: - The gateway's answers

/// One pull request of a branch.
///
/// The gateway's pull-request list (hermes_cli/web_git.py, `review_pr_list`)
/// answers one row per pull request: the branch it belongs to, its number,
/// its state and whether it is still a draft.
struct HermesPullRequest: Codable, Hashable, Identifiable {
    var branch: String?
    var draft: Bool?
    var number: Int?
    var state: String?
    var title: String?
    var url: String?

    var id: Int { number ?? 0 }
}

/// The gateway's answer to the pull-request list.
///
/// `ghReady` says whether the machine holding the checkout can answer at
/// all: without `gh` — or without a GitHub remote — there is nothing to
/// badge and nothing to filter by.
struct GitPullRequestListResponse: Decodable {
    var ghReady: Bool?
    var prs: [HermesPullRequest]?
}

// MARK: - The call

extension HermesClient {

    /// The pull requests of a repository's branches.
    ///
    /// The same call the desktop's git facade makes
    /// (apps/desktop/src/lib/desktop-git.ts, `review.prList`): one request
    /// per repository, carrying the branches to ask about and the numbers a
    /// conversation recovered from its transcript.
    func gitPullRequestList(
        path: String,
        branches: [String] = [],
        numbers: [Int] = []
    ) async throws -> GitPullRequestListResponse {
        try await post(
            "/api/git/review/pr-list",
            body: [
                "path": .string(path),
                "branches": .array(branches.map { .string($0) }),
                "numbers": .array(numbers.map { .number(Double($0)) }),
            ]
        )
    }
}

// MARK: - The buckets

/// How a pull request reads at a glance, and what the list filters on.
///
/// The desktop's five buckets (apps/desktop/src/store/pull-requests.ts,
/// `PullRequestBucket`).
enum SessionPullRequestBucket: String, CaseIterable, Identifiable, Hashable {
    case open
    case draft
    case merged
    case closed
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .open: return "開啟"
        case .draft: return "草稿"
        case .merged: return "已合併"
        case .closed: return "已關閉"
        case .none: return "無 PR"
        }
    }

    var systemImage: String {
        switch self {
        case .open: return "arrow.triangle.pull"
        case .draft: return "square.dashed"
        case .merged: return "arrow.triangle.merge"
        case .closed: return "xmark.bin"
        case .none: return "nosign"
        }
    }

    /// The chip's colour, the desktop's pull-request palette
    /// (apps/desktop/src/app/chat/pr-tag.tsx): open is the "go" green,
    /// merged the purple everyone reads as landed, draft and closed muted
    /// because neither is waiting on the reader.
    var tint: Color {
        switch self {
        case .open: return Primitive.green
        case .draft: return Palette.textQuaternary
        case .merged: return Primitive.violet
        case .closed: return Palette.danger
        case .none: return Palette.textTertiary
        }
    }

    /// The bucket a pull request falls in.
    ///
    /// The desktop's rule (apps/desktop/src/store/pull-requests.ts,
    /// `pullRequestBucket`): a merged pull request is merged, a closed one is
    /// closed, and one that is still a draft is a draft. Everything else is
    /// open.
    static func bucket(for pullRequest: HermesPullRequest) -> SessionPullRequestBucket {
        switch (pullRequest.state ?? "").lowercased() {
        case "merged":
            return .merged
        case "closed":
            return .closed
        default:
            return pullRequest.draft == true ? .draft : .open
        }
    }
}

// MARK: - The chip a row shows

/// The pull request a conversation row carries.
struct SessionPullRequestBadge: Hashable {
    var number: Int?
    var url: String?
    var bucket: SessionPullRequestBucket
    var title: String?

    /// The label the chip reads.
    var label: String {
        guard let number else { return "PR" }
        return "#\(number)"
    }
}

// MARK: - The store

/// The pull requests of the conversations' branches.
///
/// The desktop reads them with `gh` on the machine that holds the checkout
/// and mirrors the same call over the gateway's REST surface when it points
/// at a remote backend (apps/desktop/src/lib/desktop-git.ts, `review.prList`
/// → hermes_cli/web_routers/git.py → hermes_cli/web_git.py).
@MainActor
@Observable
final class SessionPullRequestBucketStore {
    /// The pull requests, keyed by the repository and the branch they belong to.
    private(set) var pullRequests: [String: HermesPullRequest] = [:]
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    /// Whether the gateway could answer: without `gh` on the machine that
    /// holds the checkout there is no state to bucket by, so the filter stays
    /// out of the menu rather than narrowing the list to nothing.
    private(set) var isAvailable = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false
    /// When each repository was last asked.
    @ObservationIgnored private var askedAt: [String: Date] = [:]
    /// The pull request numbers a conversation recovered from its transcript.
    @ObservationIgnored private var numbersBySession: [String: Int] = [:]

    /// How long a repository's answer stays good. The desktop asks again
    /// after a minute (apps/desktop/src/store/pull-requests.ts, `PR_STALE_MS`).
    private static let staleAfter: TimeInterval = 60

    /// The branches a pull request is never asked about: asking about the
    /// trunk is how a stranger's fork branch ends up badged onto a
    /// conversation (apps/desktop/src/store/pull-requests.ts, `TRUNK_BRANCHES`).
    private static let trunkBranches: Set<String> = ["dev", "develop", "main", "master", "trunk"]

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Read the pull requests of the conversations' repositories.
    ///
    /// One call per repository, the way the desktop asks `gh` per repo.
    func load(sessions: [SessionInfo], recovered: [String: Int]) async {
        numbersBySession = recovered

        var requests: [String: (branches: [String], numbers: [Int])] = [:]
        for session in sessions {
            guard let root = session.gitRepoRoot, !root.isEmpty else { continue }
            let branch = (session.gitBranch ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !branch.isEmpty, !Self.trunkBranches.contains(branch.lowercased()) else { continue }
            var entry = requests[root] ?? ([], [])
            if !entry.branches.contains(branch) {
                entry.branches.append(branch)
            }
            if let number = recovered[session.id], !entry.numbers.contains(number) {
                entry.numbers.append(number)
            }
            requests[root] = entry
        }

        let now = Date()
        let due = requests.filter { root, _ in
            guard let at = askedAt[root] else { return true }
            return now.timeIntervalSince(at) > Self.staleAfter
        }
        guard !due.isEmpty else { return }

        isLoading = true
        defer { isLoading = false }
        for (root, entry) in due {
            do {
                let response = try await client.gitPullRequestList(
                    path: root,
                    branches: entry.branches,
                    numbers: entry.numbers
                )
                askedAt[root] = now
                // Without `gh` the gateway answers with nothing to badge, and
                // a filter over nothing would hide every conversation.
                if response.ghReady == true {
                    isAvailable = true
                }
                for pullRequest in response.prs ?? [] {
                    if let branch = pullRequest.branch, !branch.isEmpty {
                        pullRequests[Self.key(root: root, branch: branch)] = pullRequest
                    }
                    if let number = pullRequest.number {
                        pullRequests[Self.key(root: root, number: number)] = pullRequest
                    }
                }
                errorMessage = nil
            } catch {
                errorMessage = Self.message(for: error)
            }
        }
    }

    /// The pull request a conversation's branch carries.
    func pullRequest(for session: SessionInfo) -> HermesPullRequest? {
        guard let root = session.gitRepoRoot, !root.isEmpty else { return nil }
        let branch = (session.gitBranch ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !branch.isEmpty, let found = pullRequests[Self.key(root: root, branch: branch)] {
            return found
        }
        // A conversation that recovered a pull request from its transcript
        // knows it by number, not by branch.
        if let number = numbersBySession[session.id],
           let found = pullRequests[Self.key(root: root, number: number)] {
            return found
        }
        return nil
    }

    /// The bucket a conversation's pull request falls in.
    ///
    /// A conversation with no branch, no pull request or an unreachable
    /// `gh` is `none` — the desktop's reading of the same three cases.
    func bucket(for session: SessionInfo) -> SessionPullRequestBucket {
        guard let pullRequest = pullRequest(for: session) else { return .none }
        return SessionPullRequestBucket.bucket(for: pullRequest)
    }

    /// The chip a conversation's row shows.
    func badge(for session: SessionInfo) -> SessionPullRequestBadge? {
        guard let pullRequest = pullRequest(for: session) else { return nil }
        return SessionPullRequestBadge(
            number: pullRequest.number,
            url: pullRequest.url,
            bucket: SessionPullRequestBucket.bucket(for: pullRequest),
            title: pullRequest.title
        )
    }

    /// The message a failure shows.
    ///
    /// A gateway without the route answers 404, and the desktop names that
    /// case itself: the filter is gone rather than broken.
    static func message(for error: Error) -> String {
        if HermesError.isMissingFeature(error) {
            return "這台閘道器沒有提供 pull request 清單，PR 篩選沒有顯示。"
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return "無法讀取 pull request 清單。"
    }

    /// The key a lookup answers: the repository plus the branch, or the
    /// repository plus the number of a pull request recovered from a transcript.
    private static func key(root: String, branch: String) -> String {
        root + "\n" + branch
    }

    private static func key(root: String, number: Int) -> String {
        root + "\n#" + String(number)
    }
}
