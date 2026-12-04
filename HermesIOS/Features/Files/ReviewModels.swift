import Foundation

// MARK: - Scope

/// The three scopes the desktop's review pane diffs against.
enum ReviewScope: String, CaseIterable, Identifiable, Hashable {
    case uncommitted
    case branch
    case lastTurn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uncommitted: return "未提交"
        case .branch: return "目前分支"
        case .lastTurn: return "上一輪"
        }
    }
}

// MARK: - Changed file

/// One file the working tree changed.
struct ReviewChange: Identifiable, Hashable {
    var id: String { path }
    var path: String
    var added: Int
    var removed: Int
    /// The porcelain status letter: M A D R C U ?.
    var status: String
    var isStaged: Bool

    var name: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    var directory: String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return "" }
        return parts.dropLast().joined(separator: "/")
    }
}

/// A folder of the review tree. A collapsed folder still shows the churn of
/// everything under it, the way the desktop aggregates its +/- counts.
struct ReviewTreeNode: Identifiable, Hashable {
    var id: String
    var name: String
    var isDirectory: Bool
    var added: Int
    var removed: Int
    var children: [ReviewTreeNode]?
    var change: ReviewChange?
}

/// A row of the flattened review tree.
struct ReviewTreeRow: Identifiable, Hashable {
    var id: String { node.id }
    var node: ReviewTreeNode
    var depth: Int
    var isExpanded: Bool
}

// MARK: - Tree building

enum ReviewTreeBuilder {
    /// The desktop's "List" view: one row per file, the parent folder dimmed.
    static func flatRows(from changes: [ReviewChange]) -> [ReviewChange] {
        changes.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// The desktop's "Tree" view: folders aggregate the churn of their
    /// descendants so a collapsed folder still shows its totals.
    static func tree(from changes: [ReviewChange]) -> [ReviewTreeNode] {
        var root = Node(key: "", name: "", added: 0, removed: 0)
        for change in changes {
            root.added += change.added
            root.removed += change.removed

            let segments = change.path.split(separator: "/").map(String.init)
            guard let fileName = segments.last else { continue }
            let directories = segments.dropLast()

            var current = root
            var prefix: [String] = []
            for directory in directories {
                prefix.append(directory)
                let key = prefix.joined(separator: "/")
                if let index = current.directories.firstIndex(where: { $0.key == key }) {
                    current = current.directories[index]
                } else {
                    current.directories.append(Node(key: key, name: directory, added: 0, removed: 0))
                    current = current.directories[current.directories.count - 1]
                }
                current.added += change.added
                current.removed += change.removed
            }
            current.files.append(
                Node(
                    key: change.path,
                    name: fileName,
                    added: change.added,
                    removed: change.removed,
                    change: change
                )
            )
        }
        return root.children()
    }

    /// Flattens the tree into the rows the list renders, honouring the folders
    /// the user opened.
    static func rows(from changes: [ReviewChange], expanded: Set<String>) -> [ReviewTreeRow] {
        var output: [ReviewTreeRow] = []
        for node in tree(from: changes) {
            append(node, depth: 0, expanded: expanded, into: &output)
        }
        return output
    }

    private static func append(
        _ node: ReviewTreeNode,
        depth: Int,
        expanded: Set<String>,
        into output: inout [ReviewTreeRow]
    ) {
        let isExpanded = expanded.contains(node.id)
        output.append(ReviewTreeRow(node: node, depth: depth, isExpanded: isExpanded))
        guard isExpanded, let children = node.children else { return }
        for child in children {
            append(child, depth: depth + 1, expanded: expanded, into: &output)
        }
    }

    private struct Node {
        var key: String
        var name: String
        var added: Int
        var removed: Int
        var directories: [Node] = []
        var files: [Node] = []
        var change: ReviewChange?

        init(key: String, name: String, added: Int, removed: Int, change: ReviewChange? = nil) {
            self.key = key
            self.name = name
            self.added = added
            self.removed = removed
            self.change = change
        }

        func children() -> [ReviewTreeNode] {
            let folders = directories
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { node in
                    ReviewTreeNode(
                        id: node.key,
                        name: node.name,
                        isDirectory: true,
                        added: node.added,
                        removed: node.removed,
                        children: node.children(),
                        change: nil
                    )
                }
            let files = files
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { node in
                    ReviewTreeNode(
                        id: node.key,
                        name: node.name,
                        isDirectory: false,
                        added: node.added,
                        removed: node.removed,
                        children: nil,
                        change: node.change
                    )
                }
            return folders + files
        }
    }
}

// MARK: - Unified diff

/// One line of a unified diff.
struct ReviewDiffLine: Identifiable, Hashable {
    enum Kind: Hashable {
        case fileHeader
        case hunkHeader
        case context
        case added
        case removed
    }

    var id = UUID()
    var kind: Kind
    var text: String
    var oldNumber: Int?
    var newNumber: Int?
}

/// Parses the unified diff the gateway returns into rows the phone can read.
enum UnifiedDiffParser {
    static func lines(from diff: String) -> [ReviewDiffLine] {
        var output: [ReviewDiffLine] = []
        var oldNumber = 0
        var newNumber = 0

        for rawLine in diff.components(separatedBy: .newlines) {
            if rawLine.hasPrefix("diff --git") || rawLine.hasPrefix("index ")
                || rawLine.hasPrefix("--- ") || rawLine.hasPrefix("+++ ")
                || rawLine.hasPrefix("new file") || rawLine.hasPrefix("deleted file")
                || rawLine.hasPrefix("similarity index") || rawLine.hasPrefix("rename ")
                || rawLine.hasPrefix("old mode") || rawLine.hasPrefix("new mode") {
                output.append(ReviewDiffLine(kind: .fileHeader, text: rawLine, oldNumber: nil, newNumber: nil))
                continue
            }

            if rawLine.hasPrefix("@@") {
                oldNumber = Self.firstNumber(in: rawLine, after: "-") ?? 0
                newNumber = Self.firstNumber(in: rawLine, after: "+") ?? 0
                output.append(ReviewDiffLine(kind: .hunkHeader, text: rawLine, oldNumber: nil, newNumber: nil))
                continue
            }

            if rawLine.hasPrefix("+") {
                output.append(ReviewDiffLine(kind: .added, text: String(rawLine.dropFirst()), oldNumber: nil, newNumber: newNumber))
                newNumber += 1
                continue
            }

            if rawLine.hasPrefix("-") {
                output.append(ReviewDiffLine(kind: .removed, text: String(rawLine.dropFirst()), oldNumber: oldNumber, newNumber: nil))
                oldNumber += 1
                continue
            }

            if rawLine.hasPrefix(" ") || rawLine.isEmpty {
                let text = rawLine.hasPrefix(" ") ? String(rawLine.dropFirst()) : ""
                output.append(ReviewDiffLine(kind: .context, text: text, oldNumber: oldNumber, newNumber: newNumber))
                oldNumber += 1
                newNumber += 1
                continue
            }

            output.append(ReviewDiffLine(kind: .context, text: rawLine, oldNumber: nil, newNumber: nil))
        }

        return output
    }

    private static func firstNumber(in header: String, after marker: Character) -> Int? {
        guard let markerIndex = header.firstIndex(of: marker) else { return nil }
        var digits = ""
        for character in header[header.index(after: markerIndex)...] {
            if character.isNumber {
                digits.append(character)
            } else if !digits.isEmpty {
                break
            }
        }
        return Int(digits)
    }
}
