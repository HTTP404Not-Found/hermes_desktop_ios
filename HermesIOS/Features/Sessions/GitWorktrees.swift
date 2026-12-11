import Foundation

// MARK: - Gateway answers

/// One branch of a repository.
///
/// The gateway's branch list (hermes_cli/web_git.py::branch_list) puts the
/// local heads first and the remote-tracking refs that have no local head
/// after them, so a row marked "remote" is a branch that cannot be checked
/// out on its own.
struct GitBranch: Codable, Hashable, Identifiable {
    var name: String
    /// Some worktree already has this branch checked out.
    var checkedOut: Bool?
    /// The repository's trunk.
    var isDefault: Bool?
    /// A remote-tracking ref with no local head.
    var isRemote: Bool?
    /// The worktree holding this branch, when one does.
    var worktreePath: String?

    var id: String { name }
}

/// One branch a new worktree can be based on
/// (hermes_cli/web_git.py::base_branch_list).
struct GitBaseBranch: Codable, Hashable, Identifiable {
    var name: String
    var isRemote: Bool?
    var isDefault: Bool?

    var id: String { name }
}

/// One worktree of a repository
/// (hermes_cli/web_git.py::worktree_list).
struct GitWorktree: Codable, Hashable, Identifiable {
    var path: String
    var branch: String?
    /// The tree the repository itself is checked out in.
    var isMain: Bool?
    /// A tree with no branch checked out.
    var detached: Bool?
    var locked: Bool?

    var id: String { path }
}

// MARK: - Gateway envelopes

/// The gateway wraps every list in one key
/// (hermes_cli/web_routers/git.py).
struct GitBranchesResponse: Decodable {
    var branches: [GitBranch]?
}

struct GitBaseBranchesResponse: Decodable {
    var branches: [GitBaseBranch]?
}

struct GitWorktreesResponse: Decodable {
    var worktrees: [GitWorktree]?
}

/// The worktree a new one was created in.
struct GitWorktreeAddResponse: Decodable {
    var path: String?
    var branch: String?
    var repoRoot: String?
}

struct GitWorktreeRemoveResponse: Decodable {
    var removed: String?
}

struct GitBranchSwitchResponse: Decodable {
    var branch: String?
}

// MARK: - Git calls

/// The git routes, called the way the desktop's own facade calls them
/// (apps/desktop/src/lib/desktop-git.ts).
extension HermesClient {

    /// The branches of a repository.
    func gitBranches(path: String) async throws -> [GitBranch] {
        let response: GitBranchesResponse = try await get(
            "/api/git/branches",
            query: [URLQueryItem(name: "path", value: path)]
        )
        return response.branches ?? []
    }

    /// The branches a new worktree can be based on.
    func gitBaseBranches(path: String) async throws -> [GitBaseBranch] {
        let response: GitBaseBranchesResponse = try await get(
            "/api/git/base-branches",
            query: [URLQueryItem(name: "path", value: path)]
        )
        return response.branches ?? []
    }

    /// The worktrees of a repository.
    func gitWorktrees(path: String) async throws -> [GitWorktree] {
        let response: GitWorktreesResponse = try await get(
            "/api/git/worktrees",
            query: [URLQueryItem(name: "path", value: path)]
        )
        return response.worktrees ?? []
    }

    /// Check a branch out in the repository's own working directory.
    ///
    /// This is the desktop's lane switch
    /// (apps/desktop/src/app/chat/sidebar/projects/workspace-group.tsx):
    /// the main tree changes branch, so the caller has to say so first.
    func gitSwitchBranch(path: String, branch: String) async throws -> String {
        let response: GitBranchSwitchResponse = try await post(
            "/api/git/branch/switch",
            body: [
                "path": .string(path),
                "branch": .string(branch),
            ]
        )
        return response.branch ?? branch
    }

    /// Create a worktree on a new branch.
    ///
    /// The body is a dictionary on purpose. The gateway spells two of these
    /// fields in camel case and the shared encoder turns a model's keys into
    /// snake case, so only raw keys survive the trip.
    func gitAddWorktree(
        path: String,
        branch: String,
        base: String?
    ) async throws -> GitWorktreeAddResponse {
        var body: [String: HermesValue] = [
            "path": .string(path),
            "name": .string(branch),
            "branch": .string(branch),
        ]
        if let base, !base.isEmpty {
            body["base"] = .string(base)
        }
        return try await post("/api/git/worktree/add", body: body)
    }

    /// Remove a worktree.
    ///
    /// The folder goes away and the branch stays, unless the removal is
    /// forced: a tree with uncommitted changes refuses to go.
    func gitRemoveWorktree(
        path: String,
        worktreePath: String,
        force: Bool
    ) async throws -> String {
        let response: GitWorktreeRemoveResponse = try await post(
            "/api/git/worktree/remove",
            body: [
                "path": .string(path),
                "worktreePath": .string(worktreePath),
                "force": .bool(force),
            ]
        )
        return response.removed ?? worktreePath
    }
}

// MARK: - Failure reading

extension HermesError {

    /// The git message a failed git call carries.
    ///
    /// The gateway answers a failed git operation with HTTP 400 and git's own
    /// stderr in the detail field
    /// (hermes_cli/web_routers/git.py::_git_op), and that text is what says
    /// whether the worktree is dirty.
    var gitDetail: String? {
        guard case .server(let status, let body) = self, status == 400 else { return nil }
        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let detail = object["detail"] as? String,
           !detail.isEmpty {
            return detail
        }
        return body.isEmpty ? nil : body
    }
}
