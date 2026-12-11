import Foundation
import SwiftUI

/// A flag the gateway may send as `true`, `1`, `"true"` or null.
///
/// Deployments differ: the desktop's own client accepts either shape, and a
/// real gateway answers `"hidden": 0` for a session. A plain `Bool?` throws a
/// type mismatch there and takes the whole payload down with it.
@propertyWrapper
struct LenientFlag: Codable, Hashable, Sendable {
    var wrappedValue: Bool?

    init(wrappedValue: Bool? = nil) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
            return
        }
        if let flag = try? container.decode(Bool.self) {
            wrappedValue = flag
            return
        }
        if let number = try? container.decode(Int.self) {
            wrappedValue = number != 0
            return
        }
        if let number = try? container.decode(Double.self) {
            wrappedValue = number != 0
            return
        }
        if let text = try? container.decode(String.self) {
            switch text.trimmingCharacters(in: .whitespaces).lowercased() {
            case "1", "true", "yes", "on": wrappedValue = true
            case "0", "false", "no", "off", "": wrappedValue = false
            default: wrappedValue = nil
            }
            return
        }
        wrappedValue = nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// A property wrapper's storage is read with `decode`, which throws
    /// `keyNotFound` *before* `LenientFlag.init(from:)` can be lenient. A real
    /// gateway leaves out a flag it has never set — `sessions[0]` on 0.21.7 has
    /// no `scheduler_owned` at all — and one absent key used to take the whole
    /// session list down with it. Absent now reads as "not set".
    func decode(_ type: LenientFlag.Type, forKey key: Key) throws -> LenientFlag {
        let value: LenientFlag? = try decodeLeniently(type, forKey: key)
        return value ?? LenientFlag()
    }

    /// Same protection for `FlexibleID`: a message row always carries an id, but
    /// a joined row that omits it must not fail the page.
    func decode(_ type: FlexibleID.Type, forKey key: Key) throws -> FlexibleID {
        let value: FlexibleID? = try decodeLeniently(type, forKey: key)
        return value ?? FlexibleID()
    }

    /// Generic on purpose: inside this body `T` is unknown, so the call lands on
    /// the standard `decodeIfPresent` instead of the overload above (which
    /// would recurse forever).
    private func decodeLeniently<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        try decodeIfPresent(type, forKey: key)
    }
}

// MARK: - Flexible decoding

/// An id the gateway spells differently per endpoint.
///
/// `TranscriptRow.as_wire_row()` (`persistence/conversation/messages.py`) sends
/// `"id": int(self.id)` — a JSON number — while session ids and most other
/// endpoints quote theirs. Declaring `String?` there threw `typeMismatch` and
/// emptied the whole transcript, so both spellings land here as a string.
@propertyWrapper
struct FlexibleID: Codable, Hashable, Sendable {
    var wrappedValue: String?

    init(wrappedValue: String? = nil) {
        self.wrappedValue = wrappedValue
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
            return
        }
        if let text = try? container.decode(String.self) {
            wrappedValue = text
            return
        }
        if let number = try? container.decode(Int.self) {
            wrappedValue = String(number)
            return
        }
        if let number = try? container.decode(Double.self) {
            wrappedValue = String(Int(number))
            return
        }
        wrappedValue = nil
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}


/// The gateway returns timestamps as ISO-8601 strings, epoch seconds or epoch
/// milliseconds depending on the endpoint, and optional fields are routinely
/// null. One decoder handles all of it.
enum HermesCoding {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) {
                guard let date = HermesCoding.date(from: string) else {
                    throw DecodingError.dataCorruptedError(in: container, debugDescription: "bad date \(string)")
                }
                return date
            }
            if let number = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "bad date")
        }
        // `convertFromSnakeCase` turns `tool_call_id` into `toolCallId`, which
        // never matches a Swift property spelled `toolCallID`. Every model in
        // this app uses the `...ID` spelling, and a mismatched required key
        // fails the whole payload, so the conversion is done here instead.
        d.keyDecodingStrategy = .custom { keys in
            AnyCodingKey(HermesCoding.propertyKey(for: keys.last?.stringValue ?? ""))
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    /// A JSON key as the Swift property it feeds: `last_active` → `lastActive`,
    /// `tool_call_id` → `toolCallID`.
    ///
    /// The abbreviations are spelled in capitals on both sides — the gateway
    /// writes `actual_cost_usd` and the model spells it `actualCostUSD`. A
    /// conversion that only camel-cases the key ends up at `actualCostUsd`,
    /// which never matches: the field stays empty, the row never reports
    /// spend, and the cost readout never appears.
    static func propertyKey(for raw: String) -> String {
        let parts = raw.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return raw }
        var key = String(parts[0])
        for part in parts.dropFirst() where !part.isEmpty {
            if initialisms.contains(part.prefix(1).uppercased() + part.dropFirst().lowercased()) {
                key += part.uppercased()
            } else {
                key += part.prefix(1).uppercased() + part.dropFirst()
            }
        }
        return key
    }

    /// The abbreviations the models spell in capitals.
    ///
    /// Only the ones this app's own field names use: `…ID` and `…USD`. The
    /// rest stay camel case on purpose — `logoUrl`, `hasApiKey` and
    /// `skillMd` are spelled that way in their models, and capitalising them
    /// would stop those fields from decoding.
    private static let initialisms: Set<String> = ["Id", "Usd"]

    /// One timestamp parser for every payload shape the gateway sends.
    ///
    /// The gateway writes ISO-8601 with microsecond fractions and a numeric
    /// offset (`2026-12-04T06:50:46.336779+00:00`), while
    /// `ISO8601DateFormatter` only reads fractional seconds up to millisecond
    /// precision. Without trimming the fraction, decoding a status or session
    /// row throws and the whole screen stays empty.
    static func date(from string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let date = isoPlain.date(from: trimmed) { return date }
        if let date = isoFractional.date(from: trimmed) { return date }
        if let date = isoFractional.date(from: millisecondFraction(trimmed)) { return date }
        if let seconds = Double(trimmed) {
            return Date(timeIntervalSince1970: seconds > 1e11 ? seconds / 1000 : seconds)
        }
        for formatter in plainFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// The same instant with the fractional part cut to milliseconds.
    private static func millisecondFraction(_ text: String) -> String {
        guard let dot = text.firstIndex(of: ".") else { return text }
        var cursor = text.index(after: dot)
        var digits = 0
        while cursor < text.endIndex, text[cursor].isNumber {
            digits += 1
            cursor = text.index(after: cursor)
        }
        guard digits > 3 else { return text }
        let cut = text.index(dot, offsetBy: 4)
        return String(text[text.startIndex..<cut]) + String(text[cursor...])
    }

    private static let isoPlain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatters: [DateFormatter] = {
        ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd"]
            .map { pattern -> DateFormatter in
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "UTC")
                formatter.dateFormat = pattern
                return formatter
            }
    }()
}

/// A `CodingKey` built from a string, so the decoder can hand back a key the
/// property names actually use.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) {
        self.stringValue = string
    }

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        self.intValue = intValue
        self.stringValue = String(intValue)
    }
}

/// Decodes a value that may be absent, null, or a different primitive.
enum FlexibleValue: Codable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([FlexibleValue])
    case object([String: FlexibleValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
            return
        }
        if let v = try? c.decode(Bool.self) { self = .bool(v); return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([FlexibleValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: FlexibleValue].self) { self = .object(v); return }
        self = .null
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    // Convenience accessors — the payload fields are optional in practice, so
    // callers read them through these rather than switching on the case.
    var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    var number: Double? {
        if case .number(let v) = self { return v }
        return nil
    }
    var bool: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }
    var array: [FlexibleValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
    var object: [String: FlexibleValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    var display: String {
        switch self {
        case .string(let v): return v
        case .number(let v): return v == v.rounded() ? String(Int(v)) : String(v)
        case .bool(let v): return String(v)
        case .null: return ""
        case .array(let v): return v.map(\.display).joined(separator: ", ")
        case .object(let v):
            return v.keys.sorted().map { "\($0): \(v[$0]!.display)" }.joined(separator: ", ")
        }
    }
}

// MARK: - Session

/// `SessionInfo` from the gateway's session list.
struct SessionInfo: Codable, Identifiable, Hashable {
    var id: String
    var title: String?
    /// The backend's own label for the conversation (`sessions.display_name`).
    /// `title` is often null, and without this the list fell back to the
    /// first message or "未命名對話".
    var displayName: String?
    var preview: String?
    var cwd: String?
    var gitBranch: String?
    var gitRepoRoot: String?
    var projectID: String?
    @LenientFlag var archived: Bool?
    @LenientFlag var pinned: Bool?
    @LenientFlag var hidden: Bool?
    @LenientFlag var unread: Bool?
    @LenientFlag var isActive: Bool?
    @LenientFlag var schedulerOwned: Bool?
    var cronExecutionID: String?
    var parentSessionID: String?
    var messageCount: Int?
    var toolCallCount: Int?
    var model: String?
    var provider: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var actualCostUSD: Double?
    var estimatedCostUSD: Double?
    var startedAt: Date?
    var lastActive: Date?
    var endedAt: Date?
    var source: String?
    var profile: String?
    @LenientFlag var isDefaultProfile: Bool?
    var connectionID: String?
    var handoffPlatform: String?
    var handoffState: String?

    var displayTitle: String {
        for candidate in [title, displayName, preview] {
            let text = (candidate ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return "未命名對話"
    }

    var subtitle: String {
        var parts: [String] = []
        if let count = messageCount, count > 0 { parts.append("\(count) 則訊息") }
        if let branch = gitBranch, !branch.isEmpty { parts.append(branch) }
        if let model, !model.isEmpty { parts.append(model) }
        return parts.isEmpty ? "尚無訊息" : parts.joined(separator: " · ")
    }

    var totalTokens: Int { (inputTokens ?? 0) + (outputTokens ?? 0) }
    var cost: Double { actualCostUSD ?? estimatedCostUSD ?? 0 }
}

struct PaginatedSessions: Codable, Hashable {
    var limit: Int?
    var offset: Int?
    var total: Int?
    var sessions: [SessionInfo]?
    var profileTotals: [String: Int]?
}

struct SidebarSessionSlice: Codable, Hashable {
    var sessions: [SessionInfo]?
    @LenientFlag var failed: Bool?
    @LenientFlag var retry: Bool?
}

struct SidebarSessionsResponse: Codable, Hashable {
    var recents: SidebarSessionSlice?
    var cron: SidebarSessionSlice?
    var messaging: SidebarSessionSlice?
}

struct SessionSearchResult: Codable, Identifiable, Hashable {
    var sessionID: String
    var snippet: String?
    var model: String?
    var role: String?
    var source: String?
    var sessionStarted: Date?
    var lastActive: Date?
    var lineageRoot: String?
    @LenientFlag var archived: Bool?
    var title: String?

    var id: String { sessionID }
}

// MARK: - Transcript

/// `SessionMessage` from the transcript endpoint.
struct SessionMessage: Codable, Identifiable, Hashable {
    var role: String?
    var content: FlexibleValue?
    var text: String?
    var displayContent: FlexibleValue?
    var displayReasoning: String?
    var displayCommentary: String?
    var displayKind: String?
    var displayMetadata: [String: FlexibleValue]?
    var args: FlexibleValue?
    var context: FlexibleValue?
    var name: String?
    var reasoning: String?
    var reasoningContent: String?
    var toolCalls: [FlexibleValue]?
    var toolCallID: String?
    var toolName: String?
    var labels: [String]?
    /// The wire row's id is an integer (`int(self.id)`), not a string.
    @FlexibleID var id: String?
    @FlexibleID var rowID: String?
    var sessionID: String?
    @LenientFlag var observed: Bool?
    @LenientFlag var active: Bool?
    @LenientFlag var compacted: Bool?
    var tokenCount: Int?
    var finishReason: String?
    var timestamp: Date?

    var resolvedRole: HermesRole {
        switch role {
        case "user": return .user
        case "system": return .system
        case "tool": return .tool
        default: return .assistant
        }
    }

    var resolvedText: String {
        if let text, !text.isEmpty { return text }
        if let displayContent, !displayContent.display.isEmpty { return displayContent.display }
        if let content, !content.display.isEmpty { return content.display }
        return ""
    }

    var resolvedReasoning: String {
        if let displayReasoning, !displayReasoning.isEmpty { return displayReasoning }
        if let reasoning, !reasoning.isEmpty { return reasoning }
        if let reasoningContent, !reasoningContent.isEmpty { return reasoningContent }
        return ""
    }
}

struct SessionMessagesResponse: Codable, Hashable {
    var sessionID: String?
    var messages: [SessionMessage]?
    var profile: String?
    var pagination: TranscriptPagination?
}

/// The transcript page state the gateway reports: on a latest-style page,
/// `hasMore` says older history exists and `nextCursor` addresses the page
/// before the loaded window (hermes_cli/web_routers/sessions.py
/// get_session_messages; the paging itself is backward,
/// persistence/.../transcript_paging.py).
struct TranscriptPagination: Codable, Hashable {
    var limit: Int?
    var offset: Int?
    var order: String?
    var returned: Int?
    var hasMore: Bool?
    var nextCursor: String?
}

// MARK: - Models

struct ModelInfoResponse: Codable, Hashable {
    var model: String?
    var provider: String?
    var autoContextLength: Int?
    var configContextLength: Int?
    var effectiveContextLength: Int?
}

struct ModelOptionProvider: Codable, Identifiable, Hashable {
    var slug: String
    var name: String?
    var models: [String]?
    var totalModels: Int?
    @LenientFlag var isCurrent: Bool?
    @LenientFlag var isUserDefined: Bool?
    var source: String?
    var aliases: [String]?
    var apiURL: String?
    var authType: String?
    @LenientFlag var authenticated: Bool?
    var keyEnv: String?
    var warning: String?
    var featuredModels: [String]?
    @LenientFlag var freeTier: Bool?
    var unavailableModels: [String]?

    var id: String { slug }
    var displayName: String { name ?? slug }
}

struct ModelOptionsResult: Codable, Hashable {
    var providers: [ModelOptionProvider]?
    var model: String?
    var provider: String?
}

// MARK: - Capabilities

struct SkillInfo: Codable, Identifiable, Hashable {
    var name: String
    var description: String?
    var category: String?
    @LenientFlag var enabled: Bool?
    var provenance: String?
    @LenientFlag var locked: Bool?
    var usage: Int?

    var id: String { name }
}

struct ToolsetInfo: Codable, Identifiable, Hashable {
    var name: String
    var label: String?
    var description: String?
    @LenientFlag var configured: Bool?
    @LenientFlag var enabled: Bool?
    var tools: [String]?

    var id: String { name }
    var displayLabel: String { label ?? name }
}

struct McpServerSummary: Codable, Identifiable, Hashable {
    var name: String
    var transport: String?
    var command: String?
    var args: [String]?
    var url: String?
    @LenientFlag var enabled: Bool?
    var tools: [String]?

    var id: String { name }
}

struct ProfileInfo: Codable, Identifiable, Hashable {
    var name: String
    var path: String?
    var displayName: String?
    var botTitle: String?
    @LenientFlag var hasEnv: Bool?
    @LenientFlag var isDefault: Bool?
    var model: String?
    var provider: String?
    var skillCount: Int?

    var id: String { name }
    var title: String { displayName ?? botTitle ?? name }
}

// MARK: - Automation

/// One scheduled job.
///
/// The gateway's stored record is looser than a strict `Codable` shape:
/// `schedule` arrives as the *parsed* object (`{kind, expr|minutes|run_at,
/// display}`), `deliver` is the delivery-target string, `context_from` a list
/// and `repeat` an object. Reading it through a keyed container makes every
/// routine fail to decode, so the job is read from a loose dictionary instead.
struct CronJob: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var prompt: String?
    /// The cron expression, interval or one-shot timestamp the job runs on.
    var schedule: String?
    var scheduleDisplay: String?
    /// `once`, `interval` or `cron`.
    var scheduleKind: String?
    @LenientFlag var enabled: Bool?
    /// Where a run's result is delivered: `origin`, `local`, a platform…
    var deliver: String?
    var model: String?
    var provider: String?
    var skills: [String]?
    var skill: String?
    var script: String?
    @LenientFlag var noAgent: Bool?
    var profile: String?
    var state: String?
    var repeatTimes: Int?
    var repeatCompleted: Int?
    @LenientFlag var catchUp: Bool?
    var contextFrom: [String]?
    var lastRunAt: Date?
    var lastStatus: String?
    var lastError: String?
    var lastDeliveryError: String?
    @LenientFlag var lastRunSilent: Bool?
    var failureStreak: Int?
    var nextRunAt: Date?

    var displayName: String { name ?? id }
    var displaySchedule: String { scheduleDisplay ?? schedule ?? "未排程" }

    init(from decoder: Decoder) throws {
        let raw = try [String: FlexibleValue](from: decoder)

        func value(_ keys: [String]) -> FlexibleValue? {
            for key in keys {
                if let found = raw[key], found != .null { return found }
            }
            return nil
        }
        func value(_ keys: String...) -> FlexibleValue? {
            value(keys)
        }
        func text(_ keys: String...) -> String? {
            guard let found = value(keys) else { return nil }
            if let string = found.string, !string.isEmpty { return string }
            if let number = found.number { return number == number.rounded() ? String(Int(number)) : String(number) }
            return nil
        }
        func flag(_ keys: String...) -> Bool? {
            guard let found = value(keys) else { return nil }
            if let bool = found.bool { return bool }
            if let number = found.number { return number != 0 }
            if let string = found.string {
                switch string.lowercased() {
                case "true", "yes", "1": return true
                case "false", "no", "0": return false
                default: return nil
                }
            }
            return nil
        }
        func count(_ keys: String...) -> Int? {
            guard let found = value(keys) else { return nil }
            if let number = found.number { return Int(number) }
            if let string = found.string, let parsed = Int(string) { return parsed }
            return nil
        }
        func moment(_ keys: String...) -> Date? {
            guard let found = value(keys) else { return nil }
            if let number = found.number {
                return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
            }
            guard let string = found.string, !string.isEmpty else { return nil }
            return HermesCoding.date(from: string)
        }
        func list(_ keys: String...) -> [String]? {
            guard let found = value(keys) else { return nil }
            if let array = found.array {
                return array.compactMap { $0.string ?? $0.number.map { String($0) } }
            }
            if let string = found.string {
                return string
                    .split(whereSeparator: { $0 == "," || $0 == "，" })
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
            return nil
        }

        id = text("id", "job_id", "jobId") ?? UUID().uuidString
        name = text("name")
        prompt = text("prompt")
        if let schedule = value("schedule")?.object {
            scheduleKind = schedule["kind"]?.string
            var expression: String?
            for key in ["expr", "expression", "cron", "value", "run_at"] {
                if let text = schedule[key]?.string, !text.isEmpty {
                    expression = text
                    break
                }
            }
            if expression == nil, let minutes = schedule["minutes"] {
                expression = minutes.display
            }
            self.schedule = expression
        } else {
            self.schedule = text("schedule")
            scheduleKind = nil
        }
        let scheduleLabel = text("schedule_display", "scheduleDisplay")
        if let scheduleLabel {
            scheduleDisplay = scheduleLabel
        } else {
            scheduleDisplay = value("schedule")?.object?["display"]?.string
        }
        enabled = flag("enabled")
        deliver = text("deliver")
        model = text("model")
        provider = text("provider")
        skills = list("skills")
        skill = text("skill")
        script = text("script")
        noAgent = flag("no_agent", "noAgent")
        profile = text("profile")
        state = text("state")
        if let repeatRecord = value("repeat")?.object {
            repeatTimes = repeatRecord["times"]?.number.map(Int.init)
            repeatCompleted = repeatRecord["completed"]?.number.map(Int.init)
        } else {
            repeatTimes = count("repeat")
            repeatCompleted = nil
        }
        catchUp = flag("catch_up", "catchUp")
        contextFrom = list("context_from", "contextFrom")
        lastRunAt = moment("last_run_at", "lastRunAt")
        lastStatus = text("last_status", "lastStatus")
        lastError = text("last_error", "lastError")
        lastDeliveryError = text("last_delivery_error", "lastDeliveryError")
        lastRunSilent = flag("last_run_silent", "lastRunSilent")
        failureStreak = count("failure_streak", "failureStreak")
        nextRunAt = moment("next_run_at", "nextRunAt")
    }
}

struct CronDeliveryTarget: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var homeEnvVar: String?
    @LenientFlag var homeTargetSet: Bool?
}

// MARK: - Messaging & webhooks

struct MessagingEnvVarInfo: Codable, Identifiable, Hashable {
    var key: String?
    var description: String?
    @LenientFlag var isSet: Bool?
    @LenientFlag var required: Bool?

    var id: String { key ?? UUID().uuidString }
}

struct MessagingPlatformInfo: Codable, Identifiable, Hashable {
    var id: String
    var name: String?
    var description: String?
    var docsURL: String?
    @LenientFlag var configured: Bool?
    @LenientFlag var enabled: Bool?
    @LenientFlag var gatewayRunning: Bool?
    var state: String?
    var errorCode: String?
    var errorMessage: String?
    var envVars: [MessagingEnvVarInfo]?
    var homeChannel: MessagingHomeChannel?
    var ingressURL: String?
    var updatedAt: Date?
    @LenientFlag var relayFronted: Bool?
    @LenientFlag var relayExclusive: Bool?
    @LenientFlag var disabledByRelay: Bool?

    var displayName: String { name ?? id }
}

struct WebhookRoute: Codable, Identifiable, Hashable {
    var name: String
    var id: String?
    @LenientFlag var enabled: Bool?
    var path: String?
    var platform: String?

    var stableID: String { id ?? name }
}

struct WebhooksResponse: Codable, Hashable {
    @LenientFlag var enabled: Bool?
    var baseURL: String?
    var subscriptions: [WebhookRoute]?
}

/// The destination a platform delivers to by default.
///
/// `gateway/config.py` → `HomeChannel.to_dict()` sends
/// `{"platform", "chat_id", "name"}` (plus optional `thread_id`), and the
/// router sends `null` when the profile has not set one. Declaring the field as
/// a plain `String?` made the whole settings screen fail with `typeMismatch`
/// the moment a real gateway answered. A bare string is still accepted, because
/// an older build could send the chat id alone.
struct MessagingHomeChannel: Codable, Hashable {
    var platform: String?
    var chatID: String?
    var name: String?
    var threadID: String?

    init(
        platform: String? = nil,
        chatID: String? = nil,
        name: String? = nil,
        threadID: String? = nil
    ) {
        self.platform = platform
        self.chatID = chatID
        self.name = name
        self.threadID = threadID
    }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let text = try? single.decode(String.self) {
            name = text.isEmpty ? nil : text
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        platform = try container.decodeIfPresent(String.self, forKey: .platform)
        chatID = try container.decodeIfPresent(String.self, forKey: .chatID)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        threadID = try container.decodeIfPresent(String.self, forKey: .threadID)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(platform, forKey: .platform)
        try container.encodeIfPresent(chatID, forKey: .chatID)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(threadID, forKey: .threadID)
    }

    /// Spelled the way the decoder's key strategy leaves them: `chat_id` and
    /// `thread_id` arrive as `chatID` / `threadID` after the snake-case pass.
    private enum CodingKeys: String, CodingKey {
        case platform
        case chatID
        case name
        case threadID
    }

    /// What the row shows: the channel's own name, else its chat id.
    var label: String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let chat = (chatID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return chat.isEmpty ? "已設定" : chat
    }
}

// MARK: - Status & config

struct StatusResponse: Codable, Hashable {
    var version: String?
    /// True when the deployment requires a sign-in for scoped endpoints.
    @LenientFlag var authRequired: Bool?
    var authProviders: [String]?
    var releaseDate: String?
    var configVersion: Int?
    var hermesHome: String?
    var activeSessions: Int?
    @LenientFlag var gatewayRunning: Bool?
    var gatewayState: String?
    var gatewaySharedWith: [String]?
    var gatewayUpdatedAt: Date?
}

struct WebAccessStatus: Codable, Hashable {
    @LenientFlag var enabled: Bool?
    var gatewayState: String?
    var gatewayURL: String?
    var lanAddress: String?
    var publicURL: String?
    var port: Int?
    var mode: String?
    @LenientFlag var nousSignedIn: Bool?

    /// The address an iPhone on the same network should use.
    var phoneURL: String? {
        if let lanAddress, !lanAddress.isEmpty {
            let host = lanAddress.contains(":") ? "\(lanAddress)" : "\(lanAddress):\(port ?? 8080)"
            return "http://\(host)"
        }
        return nil
    }
}

struct EnvVarInfo: Codable, Identifiable, Hashable {
    var description: String?
    var category: String?
    @LenientFlag var isSet: Bool?
    @LenientFlag var isPassword: Bool?
    var redactedValue: String?
    @LenientFlag var advanced: Bool?
    var tools: [String]?
    var url: String?
    var provider: String?
    var providerLabel: String?

    var id: String { url ?? provider ?? description ?? UUID().uuidString }
}

struct CuratorStatus: Codable, Hashable {
    @LenientFlag var enabled: Bool?
    @LenientFlag var paused: Bool?
    var intervalHours: Int?
    var lastRunAt: Date?
    var minIdleHours: Int?
    var staleAfterDays: Int?
    var archiveAfterDays: Int?
}

struct MemoryStatus: Codable, Hashable {
    var active: String?
    var builtinFiles: [String: Int]?
}

struct LogsResponse: Codable, Hashable {
    var file: String?
    var lines: [String]?
}

struct AudioTranscriptionResponse: Codable, Hashable {
    @LenientFlag var ok: Bool?
    var transcript: String?
    var provider: String?
}

struct AudioSpeakResponse: Codable, Hashable {
    @LenientFlag var ok: Bool?
    var dataURL: String?
    var mimeType: String?
    var provider: String?
}

/// `HermesConfig` — the settings record the gateway keeps.
struct HermesConfig: Codable, Hashable {
    struct Agent: Codable, Hashable {
        var reasoningEffort: String?
        /// An array on some gateways and a dictionary keyed by personality name
        /// on others, so it is kept as a loose value and read through
        /// `personalityNames`.
        var personalities: FlexibleValue?
        var serviceTier: String?

        var personalityNames: [String] {
            switch personalities {
            case .array(let items): return items.compactMap(\.string)
            case .object(let map): return map.keys.sorted()
            default: return []
            }
        }
    }
    struct Display: Codable, Hashable {
        @LenientFlag var showReasoning: Bool?
        var platforms: [String]?
        var personality: String?
        var skin: String?
        @LenientFlag var interimAssistantMessages: Bool?
        var busyInputMode: String?
        @LenientFlag var timestamps: Bool?
        @LenientFlag var toolProgress: Bool?
    }
    struct Desktop: Codable, Hashable {
        var fontFamily: String?
        @LenientFlag var repoScanEnabled: Bool?
        var repoScanRoots: [String]?
        var repoScanExcludePaths: [String]?
    }
    struct Terminal: Codable, Hashable {
        var cwd: String?
        var fontFamily: String?
    }
    struct Voice: Codable, Hashable {
        var maxRecordingSeconds: Int?
        @LenientFlag var autoTTS: Bool?
        var stopPhrases: [String]?
        @LenientFlag var thinkingSound: Bool?
        @LenientFlag var bargeIn: Bool?
        var bargeInThresholdMultiplier: Double?
        var silenceDuration: Double?
    }

    var agent: Agent?
    var display: Display?
    var desktop: Desktop?
    var terminal: Terminal?
    var stt: [String: FlexibleValue]?
    var voice: Voice?

    enum CodingKeys: String, CodingKey {
        case agent, display, desktop, terminal, stt, voice
    }

    /// Each section decodes on its own: one field whose shape this build does
    /// not know yet must not blank the entire settings screen.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try? container.decode(Agent.self, forKey: .agent)
        display = try? container.decode(Display.self, forKey: .display)
        desktop = try? container.decode(Desktop.self, forKey: .desktop)
        terminal = try? container.decode(Terminal.self, forKey: .terminal)
        stt = try? container.decode([String: FlexibleValue].self, forKey: .stt)
        voice = try? container.decode(Voice.self, forKey: .voice)
    }
}

// MARK: - Starmap

struct StarmapGraph: Codable, Hashable {
    var nodes: [FlexibleValue]?
    var edges: [FlexibleValue]?
    var clusters: [FlexibleValue]?
    var memory: FlexibleValue?
    var stats: [String: FlexibleValue]?
}
