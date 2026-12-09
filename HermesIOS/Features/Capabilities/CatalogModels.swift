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

    /// The identifier the hub answers for this entry.
    ///
    /// A skill installs from the hub under its own identifier, so the hub's
    /// preview and scan read the same one. A plugin never comes from the
    /// hub, so it has none.
    var hubIdentifier: String? {
        guard kind == .skills else { return nil }
        return installIdentifier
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

// MARK: - Browse mode

/// Whether this gateway serves the skill hub.
///
/// The hub endpoints are newer than the gateway that answers them, so an old
/// deployment answers 404 — or the dashboard's HTML, which is not JSON at
/// all. The hub stays hidden in that case rather than breaking the screen.
enum HubSupport: Equatable {
    /// Not asked yet.
    case unknown
    /// The gateway answered.
    case available
    /// The gateway does not know these routes.
    case unsupported
}

/// Which face of the market the phone is browsing.
enum CatalogBrowseMode: String, CaseIterable, Identifiable {
    /// The published snapshot every install comes from.
    case catalogue
    /// The gateway's own skill hub — the live sources it searches.
    case hub

    var id: String { rawValue }

    var title: String {
        switch self {
        case .catalogue: return "公開目錄"
        case .hub: return "技能市集"
        }
    }
}

// MARK: - Skill hub models
//
// The hub's own shapes. They never travel inside a CatalogEntry: a hub row
// installs by identifier, not by the snapshot's sha/subdir pair, so the two
// answer sets stay apart.

/// One source the gateway can search, as the hub sources endpoint reports it.
struct SkillHubSource: Decodable, Identifiable, Hashable {
    var id: String
    var label: String
    /// The index answers when it is available; the other sources never say.
    var available: Bool?
    /// GitHub's rate-limit flag.
    var rateLimited: Bool?
    /// False when the index already covers this source, so searching it on its
    /// own would only repeat the index.
    var searchable: Bool?
}

/// One skill the hub offers.
struct SkillHubResult: Decodable, Identifiable, Hashable {
    var name: String
    var description: String
    var source: String
    var identifier: String
    var trustLevel: String
    var repo: String?
    var tags: [String]

    var id: String { identifier }
}

/// What the hub lock file knows about a skill that is already installed.
struct SkillHubInstalledEntry: Decodable, Hashable {
    var name: String?
    var trustLevel: String?
    var scanVerdict: String?
}

/// The connected sources, the featured skills and the installed ones.
struct SkillHubSourcesResponse: Decodable {
    var sources: [SkillHubSource]?
    var indexAvailable: Bool?
    var featured: [SkillHubResult]?
    var installed: [String: SkillHubInstalledEntry]?
}

/// One search answer: the hits, where they came from and what timed out.
struct SkillHubSearchResponse: Decodable {
    var results: [SkillHubResult]?
    var sourceCounts: [String: Int]?
    var timedOut: [String]?
    var installed: [String: SkillHubInstalledEntry]?
}

/// A skill's SKILL.md and file manifest, read without installing it.
struct SkillHubPreview: Decodable {
    var name: String
    var description: String
    var source: String
    var identifier: String
    var trustLevel: String
    var repo: String?
    var tags: [String]
    var skillMd: String
    var files: [String]
}

/// One thing the scanner found.
struct SkillHubScanFinding: Decodable, Hashable {
    var severity: String
    var category: String
    var file: String
    var line: Int?
    var description: String
}

/// The optional second opinion the gateway adds to a scan. It only exists
/// when the extra scanner is installed, and its shape varies between
/// versions — so every field is optional and a mismatch only costs this one
/// block, never the whole scan.
struct SkillHubTier1: Decodable {
    var passed: Bool?
    var findings: [SkillHubTier1Finding]?

    init(from decoder: Decoder) throws {
        // A tier1 that is not an object at all must not sink the scan it
        // came with, so the block is read defensively.
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
            passed = nil
            findings = nil
            return
        }
        passed = try? container.decodeIfPresent(Bool.self, forKey: .passed)
        findings = try? container.decodeIfPresent([SkillHubTier1Finding].self, forKey: .findings)
    }

    enum CodingKeys: String, CodingKey {
        case passed
        case findings
    }
}

/// One Tier 1 finding.
struct SkillHubTier1Finding: Decodable, Hashable {
    var check: String?
    var validator: String?
    var severity: String?
    var message: String?
    var file: String?
    var line: Int?
    var secretsClass: Bool?
}

/// The scanner's verdict on one skill.
struct SkillHubScanResult: Decodable {
    var name: String
    var identifier: String
    var source: String
    var trustLevel: String
    var verdict: String
    var summary: String
    var policy: String
    var policyReason: String?
    var findings: [SkillHubScanFinding]
    var severityCounts: [String: Int]
    /// The gateway's optional Tier 1 second opinion.
    var tier1: SkillHubTier1?
}

/// One skill that ships with Hermes but installs on demand.
struct OfficialSkillInfo: Decodable, Identifiable, Hashable {
    var category: String
    var description: String
    var identifier: String
    var installed: Bool
    var name: String
    var tags: [String]

    var id: String { identifier }
}

// MARK: - Skill hub logic

/// The install policy a scan verdict allows.
enum SkillHubPolicy: String {
    case allow
    case ask
    case block
    case unknown
}

/// The safety verdict a scan reports.
enum SkillHubVerdict: String {
    case safe
    case caution
    case dangerous
    case unknown
}

/// The colour role a policy or a verdict paints in.
enum SkillHubTone {
    case positive
    case caution
    case negative
    case neutral
}

/// The hub's own arithmetic.
///
/// Everything here is pure — no gateway, no view — so the rules can be
/// checked on their own.
enum SkillHubLogic {

    /// The identifier a hit is installed under.
    ///
    /// ClawHub installs are keyed by "clawhub/<slug>" while the search hit
    /// carries the bare slug, so the lock file has to be asked under both.
    static func installIdentifier(source: String, identifier: String) -> String {
        if source.lowercased() == "clawhub", !identifier.hasPrefix("clawhub/") {
            return "clawhub/\(identifier)"
        }
        return identifier
    }

    /// The trust rank a level carries — built-in beats trusted beats
    /// community, the order the gateway dedupes by.
    static func trustRank(_ level: String) -> Int {
        switch level {
        case "builtin": return 2
        case "trusted": return 1
        default: return 0
        }
    }

    /// The label a trust level reads as.
    static func trustLabel(_ level: String) -> String {
        switch level {
        case "builtin": return "內建"
        case "trusted": return "已驗證"
        case "community": return "社群"
        default: return level.isEmpty ? "未知" : level
        }
    }

    /// The policy a raw policy string names.
    static func policy(_ raw: String) -> SkillHubPolicy {
        SkillHubPolicy(rawValue: raw) ?? .unknown
    }

    /// The verdict a raw verdict string names.
    static func verdict(_ raw: String) -> SkillHubVerdict {
        SkillHubVerdict(rawValue: raw) ?? .unknown
    }

    /// The tone a policy paints in.
    static func tone(for policy: SkillHubPolicy) -> SkillHubTone {
        switch policy {
        case .allow: return .positive
        case .ask: return .caution
        case .block: return .negative
        case .unknown: return .neutral
        }
    }

    /// The tone a verdict paints in.
    static func tone(for verdict: SkillHubVerdict) -> SkillHubTone {
        switch verdict {
        case .safe: return .positive
        case .caution: return .caution
        case .dangerous: return .negative
        case .unknown: return .neutral
        }
    }

    /// The findings counted by severity — always the four levels, so a row
    /// can ask for one without checking whether it was there.
    static func severityCounts(_ severities: [String]) -> [String: Int] {
        var counts = ["critical": 0, "high": 0, "medium": 0, "low": 0]
        for severity in severities {
            counts[severity, default: 0] += 1
        }
        return counts
    }

    /// Why a source needs a warning, or nil when it is fine.
    static func attentionReason(sourceID: String, available: Bool?, rateLimited: Bool?) -> String? {
        if rateLimited == true {
            return "\(sourceLabel(sourceID: sourceID, fallback: sourceID)) API 速率受限，設定 GITHUB_TOKEN 可以提高額度。"
        }
        if available == false {
            return "\(sourceLabel(sourceID: sourceID, fallback: sourceID)) 目前無法使用，改用其他即時來源。"
        }
        return nil
    }

    /// The name a source reads as.
    static func sourceLabel(sourceID: String, fallback: String) -> String {
        switch sourceID {
        case "official": return "官方目錄"
        case "hermes-index": return "Hermes 索引"
        case "skills-sh": return "skills.sh"
        case "well-known": return "Well-Known"
        case "url": return "直接網址"
        case "github": return "GitHub"
        case "clawhub": return "ClawHub"
        case "lobehub": return "LobeHub"
        case "browse-sh": return "browse.sh"
        default: return fallback.isEmpty ? sourceID : fallback
        }
    }

    /// The one-line summary of a search: how many, how long, and where they
    /// came from.
    static func searchMeta(
        count: Int,
        milliseconds: Int?,
        sourceCounts: [String: Int],
        timedOut: [String]
    ) -> String {
        var parts = ["\(count) 筆結果"]
        if let milliseconds {
            parts.append(String(format: "%.1f 秒", Double(milliseconds) / 1000))
        }
        let perSource = sourceCounts
            .filter { $0.value > 0 }
            .sorted { $0.key < $1.key }
            .map { "\(sourceLabel(sourceID: $0.key, fallback: $0.key)):\($0.value)" }
        if !perSource.isEmpty {
            parts.append(perSource.joined(separator: " · "))
        }
        if !timedOut.isEmpty {
            let names = timedOut
                .map { sourceLabel(sourceID: $0, fallback: $0) }
                .joined(separator: "、")
            parts.append("逾時來源：\(names)")
        }
        return parts.joined(separator: " · ")
    }
}
// MARK: - Skill hub logic end
