import Foundation
import Observation

/// The workspace tree behind the Files browser.
///
/// The gateway's read-dir answers one directory at a time, so the tree loads
/// lazily: a folder's children arrive the first time it is opened. The raw
/// listings are kept as the gateway sent them; the visible rows apply the
/// ignore rules on top.
@MainActor
@Observable
final class ProjectTreeStore {

    /// Directory path → the entries the gateway listed for it.
    private(set) var rawEntries: [String: [ProjectFileNode]] = [:]
    /// The folders the user opened.
    private(set) var expandedPaths: Set<String> = []
    /// The folders whose listing is on the way.
    private(set) var loadingPaths: Set<String> = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var rootPath: String?
    /// Whether the ignored files are revealed.
    private(set) var showIgnored = false

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredAPIKey: String?
    @ObservationIgnored private var ignoreRules = GitIgnoreRules(text: "")
    @ObservationIgnored private var ignoreRulesPath: String?

    // MARK: - Rows

    /// The tree, flattened into the rows the list renders.
    var rows: [FileTreeRow] {
        guard let rootPath else { return [] }
        var output: [FileTreeRow] = []
        append(visibleNodes(at: rootPath), depth: 0, into: &output)
        return output
    }

    private func append(_ nodes: [ProjectFileNode], depth: Int, into output: inout [FileTreeRow]) {
        for node in nodes {
            let isExpanded = expandedPaths.contains(node.path)
            output.append(
                FileTreeRow(
                    node: node,
                    depth: depth,
                    isExpanded: isExpanded,
                    isLoading: loadingPaths.contains(node.path)
                )
            )
            guard isExpanded else { continue }
            append(visibleNodes(at: node.path), depth: depth + 1, into: &output)
        }
    }

    /// The entries of one folder with the ignore rules applied.
    func visibleNodes(at path: String) -> [ProjectFileNode] {
        guard let nodes = rawEntries[path] else { return [] }
        let root = rootPath ?? path
        return nodes.filter { node in
            if AlwaysExcluded.alwaysHidden.contains(node.name) { return false }
            if showIgnored {
                return !AlwaysExcluded.revealFloor.contains(node.name)
            }
            let relative = Self.relativePath(of: node.path, under: root)
            return !ignoreRules.isIgnored(relativePath: relative, isDirectory: node.isDirectory)
        }
    }

    // MARK: - Loading

    /// Load the tree rooted at a workspace. Passing nil clears the tree.
    func load(root: String?, settings: AppSettings) async {
        let trimmed = root?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            rootPath = nil
            rawEntries = [:]
            expandedPaths = []
            errorMessage = nil
            return
        }

        if rootPath != trimmed {
            rootPath = trimmed
            rawEntries = [:]
            expandedPaths = []
            ignoreRules = GitIgnoreRules(text: "")
            ignoreRulesPath = nil
        }

        await configure(settings)
        await refresh(settings: settings)
    }

    /// Re-read the root folder and drop what was expanded.
    func refresh(settings: AppSettings) async {
        guard let rootPath else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await loadDirectory(rootPath, settings: settings)
        await loadIgnoreRules(root: rootPath, settings: settings)
    }

    /// Open or close a folder. Opening a folder that was never read asks the
    /// gateway for its listing first.
    func toggle(_ node: ProjectFileNode, settings: AppSettings) async {
        guard node.isDirectory else { return }

        if expandedPaths.contains(node.path) {
            expandedPaths.remove(node.path)
            return
        }

        expandedPaths.insert(node.path)
        if rawEntries[node.path] == nil {
            await loadDirectory(node.path, settings: settings)
        }
    }

    /// Close every open folder.
    func collapseAll() {
        expandedPaths.removeAll()
    }

    /// Reveal or hide the files `.gitignore` covers.
    func setShowIgnored(_ show: Bool) {
        showIgnored = show
    }

    private func configure(_ settings: AppSettings) async {
        let baseURL = settings.normalizedServerURL
        let apiKey = settings.apiKey
        guard configuredBaseURL != baseURL || configuredAPIKey != apiKey else { return }
        configuredBaseURL = baseURL
        configuredAPIKey = apiKey
        await client.configure(baseURL: baseURL, apiKey: apiKey)
    }

    private func loadDirectory(_ path: String, settings: AppSettings) async {
        loadingPaths.insert(path)
        defer { loadingPaths.remove(path) }

        do {
            let response = try await client.fsList(path: path)
            if let failure = response.error, !failure.isEmpty {
                errorMessage = Self.describeListingFailure(failure)
                return
            }
            rawEntries[path] = (response.entries ?? []).map {
                ProjectFileNode(name: $0.name, path: $0.path, isDirectory: $0.isDirectory ?? false)
            }
            errorMessage = nil
        } catch {
            errorMessage = Self.describe(error)
        }
    }

    /// The project's `.gitignore`. Only the root file is read: nested ignore
    /// files are the desktop's business, and a phone browsing one project does
    /// not need them.
    private func loadIgnoreRules(root: String, settings: AppSettings) async {
        let path = (root as NSString).appendingPathComponent(".gitignore")
        guard ignoreRulesPath != path else { return }

        do {
            let response = try await client.fsReadText(path: path)
            ignoreRules = GitIgnoreRules(text: response.text ?? "")
        } catch {
            // A project without a .gitignore ignores nothing.
            ignoreRules = GitIgnoreRules(text: "")
        }
        ignoreRulesPath = path
    }

    // MARK: - Helpers

    static func relativePath(of path: String, under root: String) -> String {
        let normalizedRoot = root.hasSuffix("/") ? String(root.dropLast()) : root
        guard path.hasPrefix(normalizedRoot) else { return path }
        return String(path.dropFirst(normalizedRoot.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func describeListingFailure(_ slug: String) -> String {
        switch slug {
        case "permission-denied": return "這個資料夾沒有讀取權限。"
        case "not-found": return "這個資料夾已經不存在。"
        case "read-error": return "讀取這個資料夾時發生錯誤。"
        default: return "無法讀取這個資料夾（\(slug)）。"
        }
    }

    private static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            if case .server(let status, _) = hermesError, status == 403 {
                return "gateway 不允許讀取這個工作目錄（它位於允許範圍之外）。"
            }
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }
}
