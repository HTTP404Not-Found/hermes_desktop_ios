import Foundation
import SwiftUI

// MARK: - Project tree

/// One entry of the workspace tree.
///
/// The gateway's read-dir answers with a name, a path and a directory flag.
/// Size and timestamp are not part of that answer, so they come from the
/// preview read instead of every listing.
struct ProjectFileNode: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
}

/// A visible row of the flattened tree: the node, how deep it sits and
/// whether its folder is open.
struct FileTreeRow: Identifiable, Hashable {
    var id: String { node.path }
    var node: ProjectFileNode
    var depth: Int
    var isExpanded: Bool
    var isLoading: Bool
}

// MARK: - Icons

/// The glyph the desktop paints per file type. On a phone the symbol carries
/// the same role the desktop's coloured badge did.
enum ProjectFileIcon {
    static func symbol(for node: ProjectFileNode) -> String {
        if node.isDirectory { return "folder.fill" }
        switch node.name.lowercased().split(separator: ".").last.map(String.init) {
        case "swift": return "swift"
        case "ts", "tsx", "js", "jsx", "mjs", "cjs": return "curlybraces"
        case "json", "jsonc", "yaml", "yml", "toml": return "curlybraces.square"
        case "py", "rb", "go", "rs", "java", "kt", "c", "h", "cpp", "hpp", "cs", "php": return "chevron.left.forwardslash.chevron.right"
        case "md", "markdown", "mdx": return "doc.richtext"
        case "txt", "log", "csv": return "doc.text"
        case "pdf": return "doc"
        case "png", "jpg", "jpeg", "gif", "heic", "webp": return "photo"
        case "svg": return "square.on.square"
        case "html", "htm", "xml": return "globe"
        case "css", "scss", "sass", "less": return "paintbrush"
        case "sh", "bash", "zsh", "fish": return "terminal"
        case "sql", "db", "sqlite": return "cylinder"
        case "zip", "tar", "gz", "bz2", "xz": return "archivebox"
        case "mp3", "wav", "m4a", "flac": return "music.note"
        case "mp4", "mov", "avi", "mkv": return "film"
        case "xcodeproj", "xcworkspace": return "hammer"
        case "env", "plist": return "gearshape.2"
        default: return "doc"
        }
    }
}

// MARK: - Formatting

enum FileFormatting {
    static func byteCount(_ bytes: Int) -> String {
        guard bytes >= 1024 else { return "\(bytes) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var value = Double(bytes) / 1024
        var index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return String(format: "%.1f %@", value, units[index])
    }

    /// The desktop ellipsises the middle of a long path so the project folder
    /// and the file name both stay readable.
    static func middleEllipsis(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let keep = max(6, limit - 1)
        let head = keep / 2
        let tail = keep - head
        return String(text.prefix(head)) + "…" + String(text.suffix(tail))
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_TW")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// The folder name a path ends with, the way the desktop's header shows it.
    static func folderName(of path: String) -> String {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty else { return path }
        return (trimmed as NSString).lastPathComponent
    }
}

// MARK: - Excluded names

/// The names the desktop hides from every tree whatever `.gitignore` says:
/// the VCS internals, dependency and build folders, and OS noise.
enum AlwaysExcluded {
    /// Hidden in every mode.
    static let alwaysHidden: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", "bower_components", ".venv", "venv", "env",
        "__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox", ".gradle",
        ".idea", "dist", "build", "out", "target", "vendor", "Pods", ".next", ".nuxt",
        ".svelte-kit", ".output", ".turbo", ".parcel-cache", ".cache", ".terraform", ".expo",
        ".angular", "coverage", ".DS_Store", "Thumbs.db",
    ]

    /// The floor the reveal toggle cannot go below: these names are noise the
    /// transports strip anyway, so showing them would only bloat the tree.
    static let revealFloor: Set<String> = [
        ".git", ".hg", ".svn", "node_modules", "bower_components", ".venv", "venv",
        "__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", ".tox", ".gradle",
        ".idea", "dist", "build", "target", "Pods", ".next", ".nuxt", ".svelte-kit",
        ".output", ".turbo", ".parcel-cache", ".cache", ".terraform", ".expo", ".angular",
        ".DS_Store", "Thumbs.db",
    ]
}

// MARK: - Gitignore

/// A small `.gitignore` matcher.
///
/// The desktop uses the `ignore` package; the phone ships the subset a project
/// tree actually leans on: `*`, `?`, `**`, a trailing `/` for directories, a
/// leading `/` anchored at the project root and `!` negation. The last pattern
/// that matches wins, as git does.
struct GitIgnoreRules {
    struct Pattern {
        var regex: NSRegularExpression
        var negated: Bool
        var directoryOnly: Bool
    }

    private(set) var patterns: [Pattern] = []

    init(text: String) {
        var parsed: [Pattern] = []
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }

            var negated = false
            if line.hasPrefix("!") {
                negated = true
                line.removeFirst()
            }

            var directoryOnly = false
            if line.hasSuffix("/") {
                directoryOnly = true
                line.removeLast()
            }

            var anchored = false
            if line.hasPrefix("/") {
                anchored = true
                line.removeFirst()
            } else if line.hasPrefix("**/") {
                line.removeFirst(3)
            } else if line.contains("/") {
                // A slash anywhere but the end anchors the pattern to the root.
                anchored = true
            }

            guard !line.isEmpty else { continue }
            guard let regex = Self.makeRegex(pattern: line, anchored: anchored) else { continue }
            parsed.append(Pattern(regex: regex, negated: negated, directoryOnly: directoryOnly))
        }
        patterns = parsed
    }

    /// Whether a path relative to the project root is ignored. Every ancestor
    /// is tested too, because ignoring a folder ignores everything under it.
    func isIgnored(relativePath: String, isDirectory: Bool) -> Bool {
        let components = relativePath.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return false }

        var ignored = false
        for index in components.indices {
            let candidate = components[0...index].joined(separator: "/")
            let candidateIsDirectory = index < components.count - 1 || isDirectory
            for pattern in patterns {
                if pattern.matches(candidate, isDirectory: candidateIsDirectory) {
                    ignored = !pattern.negated
                }
            }
        }
        return ignored
    }

    private static func makeRegex(pattern: String, anchored: Bool) -> NSRegularExpression? {
        var body = ""
        var index = pattern.startIndex
        while index < pattern.endIndex {
            let character = pattern[index]
            switch character {
            case "*":
                let next = pattern.index(after: index)
                if next < pattern.endIndex, pattern[next] == "*" {
                    body += ".*"
                    index = pattern.index(after: next)
                } else {
                    body += "[^/]*"
                    index = next
                }
            case "?":
                body += "[^/]"
                index = pattern.index(after: index)
            default:
                body += NSRegularExpression.escapedPattern(for: String(character))
                index = pattern.index(after: index)
            }
        }
        let prefix = anchored ? "" : "(?:.*/)?"
        return try? NSRegularExpression(pattern: "^\(prefix)\(body)$")
    }
}

private extension GitIgnoreRules.Pattern {
    func matches(_ path: String, isDirectory: Bool) -> Bool {
        if directoryOnly && !isDirectory { return false }
        let range = NSRange(path.startIndex..<path.endIndex, in: path)
        return regex.firstMatch(in: path, options: [], range: range) != nil
    }
}
