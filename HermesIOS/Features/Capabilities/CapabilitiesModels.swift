import Foundation
import SwiftUI

// MARK: - Skill provenance

/// Where a skill came from.
///
/// The origin decides what the user may change: bundled and hub skills
/// belong to the source that ships them, while learned and externally
/// mounted ones are the user's to rewrite.
enum SkillProvenance: String {
    case agent
    case bundled
    case external
    case hub

    init(raw: String?) {
        self = SkillProvenance(rawValue: raw ?? "") ?? .agent
    }

    var title: String {
        switch self {
        case .agent: return "自建"
        case .bundled: return "內建"
        case .external: return "外部"
        case .hub: return "市集"
        }
    }

    var systemImage: String {
        switch self {
        case .agent: return "sparkles"
        case .bundled: return "shippingbox.fill"
        case .external: return "folder.badge.gearshape"
        case .hub: return "storefront.fill"
        }
    }

    /// Externally mounted skills stay editable in place — the user pointed
    /// the gateway at those directories, so refusing would only breed
    /// silent local copies.
    var isEditable: Bool { self == .agent || self == .external }
}

extension SkillInfo {
    /// Skills ship switched on; the gateway only carries the flag for the
    /// ones the user turned off.
    var isEnabled: Bool { enabled ?? true }

    var provenanceKind: SkillProvenance { SkillProvenance(raw: provenance) }

    var usageCount: Int { usage ?? 0 }

    var categoryLabel: String {
        let raw = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "general" : raw
    }
}

// MARK: - SKILL.md frontmatter

/// One row of a SKILL.md frontmatter block.
struct FrontmatterEntry: Identifiable, Hashable {
    let key: String
    let value: String

    var id: String { key }
}

/// A SKILL.md split into its frontmatter rows and its body.
///
/// The desktop parses the same block for display only and never feeds it
/// back to the gateway, so this stays a display concern too.
struct SkillDocument: Hashable {
    var entries: [FrontmatterEntry] = []
    var body: String = ""

    static func parse(_ content: String) -> SkillDocument {
        guard let fence = try? NSRegularExpression(pattern: "^---\\r?\\n([\\s\\S]*?)\\r?\\n---\\r?\\n?") else {
            return SkillDocument(body: content)
        }

        let whole = NSRange(content.startIndex..., in: content)
        guard let match = fence.firstMatch(in: content, range: whole),
              let fenceRange = Range(match.range(at: 0), in: content),
              let blockRange = Range(match.range(at: 1), in: content)
        else {
            return SkillDocument(body: content)
        }

        return SkillDocument(
            entries: rows(from: String(content[blockRange])),
            body: String(content[fenceRange.upperBound...])
        )
    }

    /// Flatten the YAML block to top-level rows. A nested block keeps its
    /// indented text so nothing is silently dropped.
    private static func rows(from block: String) -> [FrontmatterEntry] {
        var entries: [FrontmatterEntry] = []
        var key: String?
        var lines: [String] = []

        func flush() {
            if let key {
                entries.append(FrontmatterEntry(key: key, value: CapabilityText.trimmed(lines.joined(separator: "\n"))))
            }
            key = nil
            lines = []
        }

        for rawLine in block.components(separatedBy: "\n") {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine

            guard let separator = line.firstIndex(of: ":") else {
                if key != nil {
                    var continuation = line
                    if continuation.hasPrefix("  ") { continuation.removeFirst(2) }
                    lines.append(continuation)
                }
                continue
            }

            let head = line[..<separator]
            guard let first = head.first,
                  first.isLetter || first.isNumber,
                  head.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
            else {
                if key != nil {
                    var continuation = line
                    if continuation.hasPrefix("  ") { continuation.removeFirst(2) }
                    lines.append(continuation)
                }
                continue
            }

            flush()
            key = String(head)
            var value = String(line[line.index(after: separator)...])
            if value.hasPrefix(" ") { value.removeFirst() }
            lines = value.isEmpty ? [] : [value]
        }

        flush()
        return entries
    }
}

/// Text helpers the capability screens share.
enum CapabilityText {
    /// The text without surrounding whitespace, or an empty string when it
    /// is missing.
    static func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension ProfileInfo {
    /// The name to show for an agent.
    ///
    /// The gateway sends an empty string for every name a profile does not
    /// set, so the first non-empty one wins and the profile id is the
    /// fallback.
    var displayTitle: String {
        for candidate in [displayName, botTitle, name] {
            let trimmed = CapabilityText.trimmed(candidate)
            if !trimmed.isEmpty { return trimmed }
        }
        return CapabilityText.trimmed(name)
    }
}

/// A stable colour seed for an agent's avatar.///
/// Swift's own hashing is seeded per process, so the same agent would
/// change colour between launches — the phone needs it to stay put.
func capabilitySeed(for name: String) -> UInt64 {
    name.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
}

/// The rules the gateway puts on a profile id.
///
/// The gateway rejects a bad name with a server error; checking it here
/// keeps the mistake from reaching the machine at all.
enum ProfileName {
    private static let pattern = "^[a-z0-9][a-z0-9_-]{0,63}$"

    static func isValid(_ name: String) -> Bool {
        let value = CapabilityText.trimmed(name)
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(value.startIndex..., in: value)
        guard let match = regex.firstMatch(in: value, range: range) else { return false }
        return match.range == range
    }

    static let hint = "只能用小寫字母、數字、底線與連字號，第一個字元必須是字母或數字，最長 64 個字元。"
}

// MARK: - Toolset shelves

/// The shelves the desktop's Tools page sorts toolsets into.
///
/// The grouping is by what a toolset lets the agent do, not by where it
/// comes from, so the phone shows the same shelves the desktop does.
enum ToolsetTheme: String, CaseIterable, Identifiable {
    case work
    case create
    case recall
    case connect
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .work: return "工作"
        case .create: return "創作"
        case .recall: return "記憶"
        case .connect: return "連結"
        case .more: return "其他"
        }
    }

    /// The toolset names that belong to this shelf. Anything the desktop
    /// does not name lands in `more`.
    static func theme(for toolset: ToolsetInfo) -> ToolsetTheme {
        for theme in ToolsetTheme.allCases where theme != .more {
            if theme.memberNames.contains(toolset.name) { return theme }
        }
        return .more
    }

    private var memberNames: [String] {
        switch self {
        case .work:
            return [
                "browser", "computer_use", "web", "terminal", "file", "code_execution",
                "cronjob", "kanban", "delegation", "todo", "clarify",
            ]
        case .create:
            return ["vision", "video", "stt", "tts", "image_gen", "video_gen"]
        case .recall:
            return ["memory", "session_search", "skills"]
        case .connect:
            return ["connections", "a2a", "homeassistant", "x_search", "messaging", "spotify"]
        case .more:
            return []
        }
    }
}

extension ToolsetInfo {
    /// Toolsets ship switched on; the gateway only carries the flag for the
    /// ones the user turned off.
    var isEnabled: Bool { enabled ?? true }

    var toolNames: [String] { tools ?? [] }

    /// The name to show for a toolset.
    ///
    /// The gateway sends an empty label for a toolset that has none, so the
    /// toolset id is the fallback.
    var displayTitle: String {
        let label = CapabilityText.trimmed(self.label)
        return label.isEmpty ? name : label
    }
}

// MARK: - MCP server state

/// What the gateway's last probe of an MCP server found.
enum McpServerState {
    case ok
    case needsAuth
    case error
    case off
    case unknown

    var title: String {
        switch self {
        case .ok: return "正常"
        case .needsAuth: return "需要授權"
        case .error: return "連線失敗"
        case .off: return "已停用"
        case .unknown: return "尚未測試"
        }
    }

    var tint: Color {
        switch self {
        case .ok: return Palette.badgeGreen
        case .needsAuth: return Palette.badgeAmber
        case .error: return Palette.badgeRed
        case .off, .unknown: return Palette.textTertiary
        }
    }

    var chip: StatusChip.Kind {
        switch self {
        case .ok: return .running
        case .needsAuth: return .warning
        case .error: return .danger
        case .off, .unknown: return .empty
        }
    }

    /// The state a server is in, given the last probe.
    ///
    /// A server that never answered is unreachable rather than signed out,
    /// so the connect-timeout sentence is read before the authentication
    /// wording — the desktop makes the same distinction.
    static func resolve(server: McpServerSummary, probe: McpProbeResult?) -> McpServerState {
        guard server.isEnabled else { return .off }
        guard let probe else { return .unknown }
        if probe.ok == true { return .ok }

        let error = probe.error ?? ""
        if !(timeoutPattern?.matches(error) ?? false), authPattern?.matches(error) == true {
            return .needsAuth
        }
        return .error
    }

    private static let authPattern = try? NSRegularExpression(
        pattern: "\\b(401|unauthorized|forbidden|invalid[_ ]?token|authentication|oauth)\\b",
        options: [.caseInsensitive]
    )

    private static let timeoutPattern = try? NSRegularExpression(
        pattern: "^Connecting to MCP server '.+' timed out after \\d+s\\b"
    )
}

private extension NSRegularExpression {
    func matches(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..., in: text)
        return firstMatch(in: text, range: range) != nil
    }
}

extension McpServerSummary {
    /// Servers the gateway lists without a flag are switched on, the way
    /// the desktop's own config reader treats them.
    var isEnabled: Bool { enabled ?? true }

    var transportLabel: String {
        let raw = CapabilityText.trimmed(transport)
        return raw.isEmpty ? "stdio" : raw
    }

    /// The one line that says how the gateway reaches this server.
    var endpointLabel: String {
        if let url, !CapabilityText.trimmed(url).isEmpty { return url }
        guard let command, !CapabilityText.trimmed(command).isEmpty else { return "—" }
        let args = (args ?? []).filter { !$0.isEmpty }
        return ([command] + args).joined(separator: " ")
    }
}

// MARK: - Toolset provider matrix

/// The provider matrix of one toolset.
struct ToolsetConfigResponse: Codable, Hashable {
    var name: String?
    var hasCategory: Bool?
    var providers: [ToolsetProviderConfig]?
    var activeProvider: String?
}

/// One provider a toolset can run on.
struct ToolsetProviderConfig: Codable, Identifiable, Hashable {
    var name: String
    var badge: String?
    var tag: String?
    var envVars: [ToolsetEnvVar]?
    var postSetup: String?
    var requiresNousAuth: Bool?
    var isActive: Bool?
    /// Server-computed readiness: `ready`, `needs_setup`, `needs_auth` or
    /// `needs_keys`.
    var status: String?

    var id: String { name }

    var statusLabel: String? {
        switch status {
        case "ready": return "可用"
        case "needs_setup": return "需要安裝"
        case "needs_auth": return "需要登入"
        case "needs_keys": return "需要金鑰"
        default: return nil
        }
    }

    var statusTint: Color {
        switch status {
        case "ready": return Palette.badgeGreen
        case "needs_setup", "needs_auth": return Palette.badgeAmber
        case "needs_keys": return Palette.badgeRed
        default: return Palette.textTertiary
        }
    }
}

/// One environment key a provider needs.
struct ToolsetEnvVar: Codable, Identifiable, Hashable {
    var key: String?
    var prompt: String?
    var url: String?
    var defaultValue: String?
    var isSet: Bool?

    enum CodingKeys: String, CodingKey {
        case key, prompt, url, isSet
        case defaultValue = "default"
    }

    var id: String { key ?? UUID().uuidString }
}

/// The model catalog of one toolset backend.
struct ToolsetModelsResponse: Codable, Hashable {
    var name: String?
    var hasModels: Bool?
    var provider: String?
    var plugin: String?
    var models: [ToolsetModel]?
    var current: String?
    var defaultValue: String?

    enum CodingKeys: String, CodingKey {
        case name, provider, plugin, models, current, hasModels
        case defaultValue = "default"
    }
}

/// One model a toolset backend can run on.
struct ToolsetModel: Codable, Identifiable, Hashable {
    var id: String
    var display: String?
    var speed: String?
    var strengths: String?
    var price: String?

    var title: String { display ?? id }
}

// MARK: - MCP probe

/// What an MCP server answered when the gateway probed it.
struct McpProbeResult: Codable, Hashable {
    var ok: Bool? = nil
    var error: String? = nil
    var tools: [McpProbeTool]? = nil
    var prompts: Int? = nil
    var resources: Int? = nil
}

/// One tool an MCP server advertises.
struct McpProbeTool: Codable, Identifiable, Hashable {
    var name: String
    var description: String?
    var schemaChars: Int?

    var id: String { name }
}

// MARK: - MCP tool filter

/// Which of a server's tools the agent is allowed to register.
///
/// `include` is a whitelist and wins when it is present — even when it is
/// empty, which means "no tools at all". Without it, `exclude` is the
/// denylist and an absent filter means every tool is on.
struct McpToolsFilter: Codable, Hashable {
    var include: [String]?
    var exclude: [String]?

    /// Whether one tool is on under this filter.
    func isEnabled(_ tool: String) -> Bool {
        if let include { return include.contains(tool) }
        return !(exclude?.contains(tool) ?? false)
    }

    /// The filter with one tool switched the other way, keeping the mode
    /// the server already used.
    func toggling(_ tool: String) -> McpToolsFilter {
        if let include {
            let names = include.contains(tool)
                ? include.filter { $0 != tool }
                : include + [tool]
            return McpToolsFilter(include: names, exclude: nil)
        }

        let current = exclude ?? []
        let names = current.contains(tool)
            ? current.filter { $0 != tool }
            : current + [tool]
        // An emptied denylist is dropped — the gateway reads "no filter" as
        // every tool being on.
        return McpToolsFilter(include: nil, exclude: names.isEmpty ? nil : names)
    }
}

/// The MCP section of the gateway's settings record.
///
/// The record is a free-form dictionary, so the tool filter is read out of
/// it loosely — one server with an unexpected entry must not hide the
/// filters of the others.
struct McpConfigRecord: Decodable {
    var mcpServers: [String: McpServerConfigEntry]?

    struct McpServerConfigEntry: Decodable {
        var tools: [String: FlexibleValue]?
    }

    /// The filter of one server, or nil when the record carries none.
    func filter(for server: String) -> McpToolsFilter? {
        guard let entry = mcpServers?[server] else { return nil }
        return McpToolsFilter(
            include: entry.tools?["include"]?.array?.compactMap(\.string),
            exclude: entry.tools?["exclude"]?.array?.compactMap(\.string)
        )
    }
}

// MARK: - Learning node

/// One node of the gateway's learning graph — a skill's editable text.
struct SkillLearningNode: Codable, Hashable {
    var content: String?
    var kind: String?
    var label: String?
    var ok: Bool?
}

// MARK: - List filters

/// The filters the skills shelf offers.
enum SkillListFilter: String, CaseIterable, Identifiable {
    case all
    case enabled
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .enabled: return "已啟用"
        case .disabled: return "已停用"
        }
    }
}

/// The filters the toolsets shelf offers.
enum ToolsetListFilter: String, CaseIterable, Identifiable {
    case all
    case enabled
    case needsSetup

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .enabled: return "已啟用"
        case .needsSetup: return "需要設定"
        }
    }
}
