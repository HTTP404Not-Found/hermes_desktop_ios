import Foundation
import SwiftUI

// MARK: - B9 agent delivery

/// A message an agent signed. The desktop's AGENT_MESSAGE_RE
/// (user-message.tsx:113): these arrive on the user role because the
/// recipient's turn runs there, but they are not the human speaking — they
/// render as a compact attributed timeline notice instead of a user bubble.
struct AgentMessageSignature {
    var sender: String
    var handle: String
    var body: String

    static let pattern = #"^(?:Message from (?:🤖\s*)?([^:\n(]{1,64}?)(?:\s*\(@([a-z0-9][a-z0-9_-]{0,63})(?:@[a-zA-Z0-9][a-zA-Z0-9_-]{0,63})?\))?:\s*|\[Message from agent '([^']{1,64})'\]\s*)([\s\S]*)$"#

    /// Compiled once: the transcript re-renders on every stream delta.
    private static let regex: NSRegularExpression? = try? NSRegularExpression(pattern: pattern)

    static func parse(_ text: String) -> AgentMessageSignature? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }

        func group(_ index: Int) -> String {
            guard index < match.numberOfRanges,
                  let found = Range(match.range(at: index), in: text) else { return "" }
            return String(text[found])
        }

        let sender = group(1).trimmingCharacters(in: .whitespaces)
        let handle = group(2).trimmingCharacters(in: .whitespaces)
        let legacy = group(3).trimmingCharacters(in: .whitespaces)
        let body = group(4).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = sender.isEmpty ? legacy : sender
        let key = handle.isEmpty ? (legacy.isEmpty ? name : legacy) : handle
        return AgentMessageSignature(
            sender: name.isEmpty ? "agent" : name,
            handle: key.isEmpty ? "agent" : key,
            body: body
        )
    }
}

/// The delivery a terminal call carries: "hermes -p <target> chat … -q
/// \"Message from …\"" is how a bot messages another one (the desktop's
/// DELIVERY_COMMAND_RE, agent-delivery.tsx:11).
enum AgentDelivery {
    static let commandPattern = #"(?:^|[;&|]\s*|\bhermes\s+)-p\s+("?)([a-z0-9][a-z0-9_-]{0,63})\1\s+chat\b[\s\S]*?-q\s+["']Message from"#

    /// Compiled once: the transcript re-renders on every stream delta.
    private static let regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: commandPattern,
        options: [.caseInsensitive]
    )

    /// The agent a delivery command addresses.
    static func target(in command: String) -> String? {
        guard let regex else { return nil }
        let range = NSRange(command.startIndex..<command.endIndex, in: command)
        guard let match = regex.firstMatch(in: command, options: [], range: range),
              match.numberOfRanges > 2,
              let found = Range(match.range(at: 2), in: command) else { return nil }
        return String(command[found]).lowercased()
    }

    /// The reply a delivery brings back (the desktop's replyTextFromResult):
    /// the output, unwrapped from a JSON document when it is one, without the
    /// session bookkeeping lines.
    static func replyBody(from output: String) -> String {
        var raw = output
        if raw.trimmingCharacters(in: .whitespaces).hasPrefix("{"),
           let data = raw.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let inner = object["output"] as? String {
            raw = inner
        }
        let kept = raw.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("session_id:") }
        return kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// What a terminal call leaves behind when it was a delivery.
struct AgentDeliveryInfo {
    var target: String
    var reply: String
    var pending: Bool
}

extension AgentDelivery {
    /// The delivery a call carries, if it is one. A failed delivery stays a
    /// normal tool row (the desktop falls through to it as well).
    static func info(call: HermesToolCall, result: HermesToolResult?) -> AgentDeliveryInfo? {
        guard call.name == "terminal" else { return nil }
        guard let command = call.arguments?["command"]?.string, !command.isEmpty else { return nil }
        guard let target = target(in: command) else { return nil }
        if let result, result.isError || ToolOutput.isError(result.output) { return nil }
        let pending = result == nil
        var reply = pending ? "" : replyBody(from: result?.output ?? "")
        // The recipient may echo its own signature back.
        if let echoed = AgentMessageSignature.parse(reply) { reply = echoed.body }
        return AgentDeliveryInfo(target: target, reply: reply, pending: pending)
    }
}

// MARK: - Notices

/// The compact, centred notice an agent's message renders as (the desktop's
/// AgentMessageNote): the delivered text one tap away instead of a bubble.
struct AgentMessageNote: View {
    var sender: String
    /// The delivered text, one tap away instead of a bubble.
    var text: String

    var body: some View {
        VStack(alignment: .center, spacing: 3) {
            HStack(spacing: 5) {
                Text("🤖")
                    .font(.system(size: 13))
                Text("來自 " + sender + " 的訊息")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.center)
            }

            if !text.isEmpty {
                DisclosureGroup {
                    Text(text)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                .fill(Palette.sunken)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                        }
                } label: {
                    Text("顯示訊息")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
    }
}

/// The receipt a delivery leaves in the tool feed (the desktop's
/// AgentDeliveryNotice): who was messaged, and what came back.
struct AgentDeliveryNotice: View {
    var info: AgentDeliveryInfo

    var body: some View {
        VStack(alignment: .center, spacing: 3) {
            HStack(spacing: 5) {
                Text("🤖")
                    .font(.system(size: 13))
                Text(info.pending ? "正在傳訊給 " + info.target + "…" : "已傳訊給 " + info.target)
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.center)
            }

            if !info.pending && !info.reply.isEmpty {
                VStack(alignment: .center, spacing: 3) {
                    HStack(spacing: 5) {
                        Text("🤖")
                            .font(.system(size: 13))
                        Text("來自 " + info.target + " 的訊息")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                    }

                    DisclosureGroup {
                        Text(info.reply)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background {
                                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                    .fill(Palette.sunken)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                            }
                    } label: {
                        Text("顯示訊息")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
    }
}
