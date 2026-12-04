import Foundation
import Observation

/// The working-tree changes the agent made, and the actions the phone is
/// allowed to take on them.
///
/// Staging and reverting are destructive, so the view asks for a confirmation
/// before it calls into here; the store only carries the action out.
@MainActor
@Observable
final class ReviewStore {

    private(set) var scope: ReviewScope = .uncommitted
    /// Starts as the flat list: a tree that opens fully collapsed hides every
    /// file behind a folder and reads as an empty screen.
    private(set) var isTreeMode = false
    private(set) var changes: [ReviewChange] = []
    private(set) var expandedFolders: Set<String> = []
    private(set) var isLoading = false
    private(set) var isMutating = false
    private(set) var errorMessage: String?
    private(set) var busyPaths: Set<String> = []
    /// The unified diff of a file, once it was asked for.
    private(set) var diffs: [String: String] = [:]
    /// The base ref the current scope diffs against.
    private(set) var baseRef: String?
    private(set) var workingRoot: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredAPIKey: String?

    // MARK: - Rows

    /// The changed files as a folder tree.
    var treeRows: [ReviewTreeRow] {
        ReviewTreeBuilder.rows(from: changes, expanded: expandedFolders)
    }

    /// The changed files as a flat list, the desktop's "List" view.
    var flatChanges: [ReviewChange] {
        ReviewTreeBuilder.flatRows(from: changes)
    }

    var addedCount: Int { changes.reduce(0) { $0 + $1.added } }
    var removedCount: Int { changes.reduce(0) { $0 + $1.removed } }

    // MARK: - Loading

    /// Load the changes of a workspace. Passing nil clears the list.
    func load(root: String?, settings: AppSettings) async {
        let trimmed = root?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            workingRoot = nil
            changes = []
            diffs = [:]
            errorMessage = nil
            return
        }

        if workingRoot != trimmed {
            workingRoot = trimmed
            changes = []
            diffs = [:]
            expandedFolders = []
        }

        await configure(settings)
        await refresh(settings: settings)
    }

    /// Re-read the current scope.
    func refresh(settings: AppSettings) async {
        guard let workingRoot else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let response = try await client.gitReviewList(path: workingRoot, scope: scope.rawValue, base: baseRef)
            changes = (response.files ?? []).map {
                ReviewChange(
                    path: $0.path,
                    added: $0.added ?? 0,
                    removed: $0.removed ?? 0,
                    status: $0.status ?? "M",
                    isStaged: $0.staged ?? false
                )
            }
            if let base = response.base { baseRef = base }
            diffs = [:]
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// Switch the scope the review diffs against.
    func setScope(_ scope: ReviewScope, settings: AppSettings) async {
        guard scope != self.scope else { return }
        self.scope = scope
        expandedFolders = []
        await refresh(settings: settings)
    }

    /// Switch between the folder tree and the flat list. Opening the tree
    /// expands the top level, so the files are visible straight away.
    func setTreeMode(_ isTree: Bool) {
        isTreeMode = isTree
        guard isTree, expandedFolders.isEmpty else { return }
        expandedFolders = Set(changes.compactMap { change -> String? in
            let parts = change.path.split(separator: "/").map(String.init)
            guard parts.count > 1 else { return nil }
            return parts[0]
        })
    }

    /// Open or close a folder of the review tree.
    func toggleFolder(_ node: ReviewTreeNode) {
        if expandedFolders.contains(node.id) {
            expandedFolders.remove(node.id)
        } else {
            expandedFolders.insert(node.id)
        }
    }

    // MARK: - Diff

    /// The unified diff of one file. The diff is read-only on the phone: the
    /// gateway has no call that would write one back.
    func diff(for change: ReviewChange) async -> String? {
        guard let workingRoot else { return nil }
        if let cached = diffs[change.path] { return cached }

        do {
            let text = try await client.gitReviewDiff(
                path: workingRoot,
                file: change.path,
                scope: scope.rawValue,
                base: baseRef,
                staged: change.isStaged
            )
            diffs[change.path] = text
            return text
        } catch {
            errorMessage = Self.describe(error)
            return nil
        }
    }

    // MARK: - Mutations

    /// Stage or unstage one file.
    func setStaged(_ change: ReviewChange, staged: Bool, settings: AppSettings) async {
        guard let workingRoot else { return }
        busyPaths.insert(change.path)
        defer { busyPaths.remove(change.path) }

        do {
            if staged {
                try await client.gitStageReviewFile(path: workingRoot, file: change.path)
            } else {
                try await client.gitUnstageReviewFile(path: workingRoot, file: change.path)
            }
            await refresh(settings: settings)
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// Stage every file that is not staged yet.
    func stageAll(settings: AppSettings) async {
        guard let workingRoot else { return }
        let pending = changes.filter { !$0.isStaged }
        guard !pending.isEmpty else { return }

        isMutating = true
        defer { isMutating = false }

        for change in pending {
            busyPaths.insert(change.path)
            do {
                try await client.gitStageReviewFile(path: workingRoot, file: change.path)
            } catch {
                errorMessage = Self.describe(error)
                busyPaths.remove(change.path)
                await refresh(settings: settings)
                return
            }
            busyPaths.remove(change.path)
        }
        await refresh(settings: settings)
    }

    /// Discard the working-tree changes of one file.
    func revert(_ change: ReviewChange, settings: AppSettings) async {
        guard let workingRoot else { return }
        busyPaths.insert(change.path)
        defer { busyPaths.remove(change.path) }

        do {
            try await client.gitRevertReviewFile(path: workingRoot, file: change.path)
            await refresh(settings: settings)
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// Discard the working-tree changes of every file.
    func revertAll(settings: AppSettings) async {
        guard let workingRoot else { return }
        isMutating = true
        defer { isMutating = false }

        for change in changes {
            busyPaths.insert(change.path)
            do {
                try await client.gitRevertReviewFile(path: workingRoot, file: change.path)
            } catch {
                errorMessage = Self.describe(error)
                busyPaths.remove(change.path)
                await refresh(settings: settings)
                return
            }
            busyPaths.remove(change.path)
        }
        await refresh(settings: settings)
    }

    // MARK: - Helpers

    private func configure(_ settings: AppSettings) async {
        let baseURL = settings.normalizedServerURL
        let apiKey = settings.apiKey
        guard configuredBaseURL != baseURL || configuredAPIKey != apiKey else { return }
        configuredBaseURL = baseURL
        configuredAPIKey = apiKey
        await client.configure(baseURL: baseURL, apiKey: apiKey)
    }

    private static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            if case .server(let status, _) = hermesError, status == 403 {
                return "gateway 不允許存取這個工作目錄的 git 狀態。"
            }
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }
}
