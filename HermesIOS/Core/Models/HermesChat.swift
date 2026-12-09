import Foundation
import SwiftUI

// MARK: - Role

enum HermesRole: String, Codable, Sendable {
    case user, assistant, system, tool

    var tint: Color {
        switch self {
        case .user: return Primitive.blue
        case .assistant: return Primitive.violet
        case .system: return Palette.textTertiary
        case .tool: return Palette.badgeGreen
        }
    }

    var label: String {
        switch self {
        case .user: return "你"
        case .assistant: return "Hermes"
        case .system: return "系統"
        case .tool: return "工具"
        }
    }
}

// MARK: - Loose JSON value

extension FlexibleValue {
    /// The loosely-typed tool argument shape, as a printable value.
    var hermesValue: HermesValue {
        switch self {
        case .string(let v): return .string(v)
        case .number(let v): return .number(v)
        case .bool(let v): return .bool(v)
        case .array(let v): return .array(v.map(\.hermesValue))
        case .object(let v): return .object(v.mapValues(\.hermesValue))
        case .null: return .null
        }
    }
}

/// Tool arguments are arbitrary JSON; one case keeps them printable.
enum HermesValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([HermesValue])
    case object([String: HermesValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([HermesValue].self) {
            self = .array(v)
        } else if let v = try? c.decode([String: HermesValue].self) {
            self = .object(v)
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
        }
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

    var displayString: String {
        switch self {
        case .string(let v): return v
        case .number(let v): return v == v.rounded() ? String(Int(v)) : String(v)
        case .bool(let v): return String(v)
        case .null: return "null"
        case .array(let v): return "[\(v.map(\.displayString).joined(separator: ", "))]"
        case .object(let v):
            return "{\(v.keys.sorted().map { "\($0): \(v[$0]!.displayString)" }.joined(separator: ", "))}"
        }
    }

    // Convenience accessors — a tool argument is optional in practice, so
    // callers read it through these rather than switching on the case.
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
    var array: [HermesValue]? {
        if case .array(let v) = self { return v }
        return nil
    }
    var object: [String: HermesValue]? {
        if case .object(let v) = self { return v }
        return nil
    }
}

// MARK: - Tool calls

struct HermesToolCall: Codable, Identifiable, Hashable, Sendable {
    enum State: String, Codable, Sendable {
        case pending, running, succeeded, failed

        var isTerminal: Bool { self == .succeeded || self == .failed }
    }

    var id: String
    var name: String
    var arguments: [String: HermesValue]?
    var state: State
    var startedAt: Date?
    var finishedAt: Date?

    var duration: TimeInterval? {
        guard let startedAt, let finishedAt else { return nil }
        return finishedAt.timeIntervalSince(startedAt)
    }
}

struct HermesToolResult: Codable, Hashable, Sendable {
    var toolCallID: String
    var output: String
    var isError: Bool
    var preview: String?
    /// How long the tool ran, when the gateway reported it.
    var duration: TimeInterval?
    /// The one line worth showing while the row is collapsed — a title, a
    /// summary, the path. The whole document can be a page of JSON.
    var headline: String?

    enum CodingKeys: String, CodingKey {
        case toolCallID, output, isError, preview, duration, headline
    }

    init(
        toolCallID: String,
        output: String,
        isError: Bool,
        preview: String? = nil,
        duration: TimeInterval? = nil,
        headline: String? = nil
    ) {
        self.toolCallID = toolCallID
        self.output = output
        self.isError = isError
        self.preview = preview
        self.duration = duration
        self.headline = headline
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        toolCallID = try c.decode(String.self, forKey: .toolCallID)
        output = try c.decodeIfPresent(String.self, forKey: .output) ?? ""
        isError = try c.decodeIfPresent(Bool.self, forKey: .isError) ?? false
        preview = try c.decodeIfPresent(String.self, forKey: .preview)
        headline = try c.decodeIfPresent(String.self, forKey: .headline)
    }
}

// MARK: - Turn

/// One rendered turn in the transcript. Built from `SessionMessage` and
/// mutated live while a turn streams.
struct HermesTurn: Identifiable, Hashable {
    var id: String
    var role: HermesRole
    var text: String = ""
    var reasoning: String = ""
    var toolCalls: [HermesToolCall] = []
    var toolResults: [String: HermesToolResult] = [:]
    /// The background process this turn reports, if it is one.
    ///
    /// The gateway marks such a message with `display_kind ==
    /// "process_complete"`; the desktop draws it as an expandable line rather
    /// than as ordinary text.
    var backgroundProcess: HermesBackgroundProcess?
    var createdAt: Date = Date()
    var isStreaming: Bool = false

    var plainText: String { text }

    init(id: String = UUID().uuidString, role: HermesRole) {
        self.id = id
        self.role = role
    }

    init(message: SessionMessage) {
        id = message.id ?? message.rowID ?? UUID().uuidString
        role = message.resolvedRole
        text = message.resolvedText
        reasoning = message.resolvedReasoning
        backgroundProcess = HermesBackgroundProcess(message: message)
        createdAt = message.timestamp ?? Date()

        var calls: [HermesToolCall] = []
        for raw in message.toolCalls ?? [] {
            guard let fields = raw.object else { continue }
            let name = fields["name"]?.string ?? fields["function"]?.object?["name"]?.string ?? "tool"
            let callID = fields["id"]?.string ?? fields["call_id"]?.string ?? UUID().uuidString
            var args: [String: HermesValue] = [:]
            // The gateway stores the arguments as the JSON string the model
            // emitted, under `function.arguments`.
            let raw = fields["function"]?.object?["arguments"] ?? fields["arguments"]
            if let object = raw?.object {
                args = object.mapValues(\.hermesValue)
            } else if let text = raw?.string,
                      let object = ToolOutput.json(text) as? [String: Any] {
                args = object.mapValues(HermesGatewaySocket.toValue)
            }
            calls.append(
                HermesToolCall(id: callID, name: name, arguments: args, state: .succeeded, startedAt: nil, finishedAt: nil)
            )
        }
        toolCalls = calls
    }
}

extension HermesTurn {
    /// Build a transcript, folding every `tool` message's output into the call
    /// it answers.
    ///
    /// The gateway keeps a call and its output as separate rows; a tool row is
    /// only readable when the command and what it printed sit together, and it
    /// must not also be printed on its own — that is what put raw JSON under a
    /// "工具" label beside the real card.
    static func transcript(from messages: [SessionMessage]) -> [HermesTurn] {
        var turns: [HermesTurn] = []
        for message in messages {
            // A row the gateway marks hidden carries nothing for the reader —
            // except an assistant row, which can still hold the tool calls the
            // desktop shows. Those stay; only the text goes.
            if message.displayKind == "hidden" {
                if message.resolvedRole == .assistant, !(message.toolCalls ?? []).isEmpty {
                    var turn = HermesTurn(message: message)
                    turn.text = ""
                    turns.append(turn)
                }
                continue
            }
            guard message.resolvedRole == .tool else {
                turns.append(HermesTurn(message: message))
                continue
            }

            let output = message.resolvedText
            let failed = ToolOutput.isError(output)
            let parsed = ToolOutput.json(output)
            let headline = ToolOutput.headline(parsed)
                ?? ToolOutput.firstLine(ToolOutput.readableText(parsed ?? output) ?? output)
            let callID = message.toolCallID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            // The newest call with that id that is still unanswered: tool-call
            // ids are not unique across turns.
            if !callID.isEmpty,
               let index = turns.indices.reversed().first(where: { i in
                   turns[i].toolResults[callID] == nil && turns[i].toolCalls.contains { $0.id == callID }
               }) {
                turns[index].toolResults[callID] = HermesToolResult(
                    toolCallID: callID, output: output, isError: failed, headline: headline
                )
                if failed, let call = turns[index].toolCalls.firstIndex(where: { $0.id == callID }) {
                    turns[index].toolCalls[call].state = .failed
                }
                continue
            }

            // Nothing to answer: its assistant row is off the page, or the
            // gateway stored no id. It still reads as a tool call of its own.
            let id = callID.isEmpty ? (message.id ?? message.rowID ?? UUID().uuidString) : callID
            var turn = HermesTurn(id: message.id ?? message.rowID ?? UUID().uuidString, role: .tool)
            turn.createdAt = message.timestamp ?? Date()
            turn.toolCalls = [
                HermesToolCall(
                    id: id, name: message.toolName ?? "tool", arguments: nil,
                    state: failed ? .failed : .succeeded, startedAt: nil, finishedAt: nil
                )
            ]
            turn.toolResults = [
                id: HermesToolResult(toolCallID: id, output: output, isError: failed, headline: headline)
            ]
            turns.append(turn)
        }
        return turns
    }
}

// MARK: - Stream events

/// Events the gateway pushes over the WebSocket while a turn runs.
///
/// These mirror the gateway's own event types — the `type` string is the
/// stable contract, and an unknown type is ignored rather than fatal.
enum HermesStreamEvent: Sendable {
    case messageStart(sessionID: String, messageID: String, generation: Int?)
    case textDelta(messageID: String, text: String, segment: Int?)
    case interimText(messageID: String, text: String)
    case reasoningDelta(messageID: String, text: String)
    case toolGenerating(name: String)
    case toolCallStart(id: String, name: String, arguments: [String: HermesValue]?)
    case toolProgress(id: String, message: String, percent: Double?)
    case toolCallEnd(
        id: String,
        name: String,
        state: HermesToolCall.State,
        output: String?,
        durationSeconds: Double?,
        isError: Bool,
        headline: String? = nil
    )
    case usage(inputTokens: Int, outputTokens: Int, costUSD: Double?)
    case todosUpdated
    case sessionInfo(generation: Int?)
    case error(String)
    /// The turn ended. `finalText` is what the gateway delivered in the
    /// completion itself — a gateway that does not stream puts the reply
    /// there, and dropping it left an empty bubble.
    case completed(sessionID: String, finalText: String?)
}
