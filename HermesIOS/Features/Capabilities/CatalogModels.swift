import Foundation
import SwiftUI

// MARK: - Kind

/// Which catalogue the phone is browsing.
enum CatalogKind: String, CaseIterable, Identifiable {
    case plugins
    case skills

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plugins: return "外掛"
        case .skills: return "技能"
        }
    }

    var fileName: String { "\(rawValue).json" }

    /// The size of the published snapshot. The skills feed is an order of
    /// magnitude larger, so the phone says so before it pulls it.
    var downloadHint: String {
        switch self {
        case .plugins: return "約 6 MB"
        case .skills: return "約 68 MB"
        }
    }

    var systemImage: String {
        switch self {
        case .plugins: return "puzzlepiece.extension.fill"
        case .skills: return "wand.and.stars"
        }
    }
}

// MARK: - Entry

/// One row of the published catalogue.
struct CatalogEntry: Identifiable, Hashable {
    var kind: CatalogKind
    var identifier: String
    var name: String
    var details: String
    var overview: String
    var category: String
    var categoryLabel: String
    var source: String
    var tier: String
    var author: String
    var version: String
    var license: String
    var repo: String
    var sha: String
    var subdir: String
    var requiresHermes: String
    var tags: [String]
    var platforms: [String]
    var commands: [String]
    var requirements: [String]
    var tools: [String]
    var hooks: [String]
    var docsURL: String
    var sourceURL: String
    var imageURL: String
    var screenshots: [String]
    /// The identifier the hub install takes. Skills only.
    var installIdentifier: String?
    var stars: Int?
    var addedAt: String?
    var updatedAt: String?
    /// The curated hero rank the feed carries.
    var featured: Int?
    /// The lowercased haystack the search runs over.
    var searchText: String

    var id: String { "\(kind.rawValue):\(source):\(identifier)" }

    var displayName: String { name.isEmpty ? identifier : name }

    var displayCategory: String {
        MarketplaceNaming.catalogLabel(categoryLabel.isEmpty ? category : categoryLabel)
    }

    var displaySource: String {
        MarketplaceNaming.catalogLabel(source.isEmpty ? tier : source)
    }

    var tierLabel: String {
        switch tier {
        case "official", "bundled": return "官方"
        case "verified": return "已驗證"
        case "community": return "社群"
        default: return ""
        }
    }

    var isInstallable: Bool {
        kind == .plugins || installIdentifier != nil
    }
}

// MARK: - Facets & sort

/// The catalogue's filter state. Filters combine as AND across groups and OR
/// within one, the way the desktop's `filterCatalog` does.
struct CatalogFacets: Hashable {
    var sources: Set<String> = []
    var categories: Set<String> = []
    var tags: Set<String> = []
    var installedOnly = false
    var updatesOnly = false

    var isEmpty: Bool {
        sources.isEmpty && categories.isEmpty && tags.isEmpty && !installedOnly && !updatesOnly
    }

    var activeCount: Int {
        sources.count + categories.count + tags.count + (installedOnly ? 1 : 0) + (updatesOnly ? 1 : 0)
    }
}

enum CatalogSort: String, CaseIterable, Identifiable {
    case discover
    case stars
    case newest
    case updated
    case name

    var id: String { rawValue }

    var title: String {
        switch self {
        case .discover: return "探索"
        case .stars: return "熱門"
        case .newest: return "最新上架"
        case .updated: return "最近更新"
        case .name: return "名稱"
        }
    }
}

// MARK: - Parsing

enum CatalogParser {

    /// The published snapshot is a plain JSON array. It is read with
    /// `JSONSerialization` rather than `Codable` because the feed's rows are
    /// heterogeneous — a missing or renamed field must not fail the whole
    /// snapshot the way a synthesised decoder would.
    static func entries(from data: Data, kind: CatalogKind) throws -> [CatalogEntry] {
        let root = try JSONSerialization.jsonObject(with: data)
        guard let rows = root as? [[String: Any]] else {
            throw HermesError.decoding("目錄格式無法解讀")
        }

        var output: [CatalogEntry] = []
        var seen = Set<String>()

        for row in rows {
            guard let entry = entry(from: row, kind: kind) else { continue }
            guard seen.insert(entry.id).inserted else { continue }
            output.append(entry)
        }
        return output
    }

    private static func entry(from row: [String: Any], kind: CatalogKind) -> CatalogEntry? {
        let rawName = text(row, "name")
        let identifier = text(row, "identifier") ?? rawName
        guard !identifier.isEmpty else { return nil }

        let capabilities = row["capabilities"] as? [String: Any] ?? [:]
        let source = kind == .plugins ? text(row, "tier") : text(row, "source")
        let category = text(row, "category").isEmpty ? "uncategorized" : text(row, "category")

        let tags = strings(row, "tags")
        let tools = strings(capabilities, "providesTools")
        let hooks = strings(capabilities, "providesHooks")
        let commands = strings(row, "commands")
        let requirements = kind == .plugins
            ? strings(capabilities, "requiresEnv")
            : strings(row, "envVars")

        let name = rawName.isEmpty ? identifier : rawName
        let entry = CatalogEntry(
            kind: kind,
            identifier: identifier,
            name: name,
            details: text(row, "description"),
            overview: text(row, "overview"),
            category: category,
            categoryLabel: text(row, "categoryLabel").isEmpty ? category : text(row, "categoryLabel"),
            source: source.isEmpty ? "built-in" : source,
            tier: kind == .plugins ? tierOf(source) : source,
            author: text(row, "maintainer").isEmpty ? text(row, "author") : text(row, "maintainer"),
            version: text(row, "version"),
            license: text(row, "license"),
            repo: text(row, "repo"),
            sha: text(row, "sha"),
            subdir: text(row, "subdir"),
            requiresHermes: text(row, "requiresHermes"),
            tags: tags,
            platforms: strings(row, "platforms"),
            commands: commands,
            requirements: requirements,
            tools: tools,
            hooks: hooks,
            docsURL: webURL(text(row, "docsUrl")),
            sourceURL: webURL(text(row, "repo").isEmpty ? text(row, "sourceUrl") : text(row, "repo")),
            imageURL: webURL(text(row, "image")),
            screenshots: strings(row, "screenshots").compactMap { webURL($0) },
            installIdentifier: kind == .skills ? installIdentifier(for: row) : nil,
            stars: number(row, "stars").map { Int($0) },
            addedAt: text(row, "addedAt"),
            updatedAt: text(row, "updatedAt"),
            featured: number(row, "featured").map { Int($0) }.flatMap { $0 > 0 ? $0 : nil },
            searchText: ""
        )

        var withSearch = entry
        withSearch.searchText = [
            entry.name, entry.details, entry.overview, entry.author,
            entry.category, entry.categoryLabel, entry.source,
        ]
        .joined(separator: " ")
        .lowercased()
        + " "
        + (tags + tools + hooks + entry.platforms + requirements + commands).joined(separator: " ").lowercased()

        return withSearch
    }

    /// The identifier the hub install takes. Older snapshots omit it for local
    /// skills, and the bundled ones are not in the hub at all.
    private static func installIdentifier(for row: [String: Any]) -> String? {
        let explicit = text(row, "installIdentifier")
        if !explicit.isEmpty { return explicit }

        let identifier = text(row, "identifier")
        let name = text(row, "name")
        let source = text(row, "source")

        if identifier.isEmpty {
            if source == "built-in" { return nil }
            if source == "optional" { return "official/\(name)" }
            return name.isEmpty ? nil : name
        }
        if source.lowercased() == "clawhub" && !identifier.hasPrefix("clawhub/") {
            return "clawhub/\(identifier)"
        }
        return identifier
    }

    /// The catalogue's trust tier, the way the desktop's `pluginTier` reads it.
    private static func tierOf(_ source: String) -> String {
        switch source {
        case "official", "bundled": return "official"
        case "verified": return "verified"
        default: return "community"
        }
    }

    // MARK: Readers

    private static func text(_ row: [String: Any], _ key: String) -> String {
        guard let value = row[key] as? String else { return "" }
        return value
    }

    private static func number(_ row: [String: Any], _ key: String) -> Double? {
        if let value = row[key] as? NSNumber { return value.doubleValue }
        if let value = row[key] as? Double { return value }
        if let value = row[key] as? Int { return Double(value) }
        return nil
    }

    private static func strings(_ row: [String: Any], _ key: String) -> [String] {
        guard let values = row[key] as? [Any] else { return [] }
        return values.compactMap { $0 as? String }.filter { !$0.isEmpty }
    }

    /// Only web pages are shown; anything else in the feed is ignored, the way
    /// the desktop's `webUrl` does.
    private static func webURL(_ raw: String) -> String {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else { return "" }
        guard scheme == "https" || scheme == "http" else { return "" }
        return url.absoluteString
    }
}
