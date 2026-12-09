import Foundation

/// A background process that finished, as the gateway reports it.
///
/// The desktop shows these as a quiet, expandable line in the transcript
/// (apps/desktop/src/components/assistant-ui/thread/system-message.tsx,
/// `BackgroundResult`). The gateway marks the message with
/// `display_kind == "process_complete"`; the title comes from the
/// message's `display_metadata`, and the body from the message content
/// (apps/desktop/src/lib/chat-messages/hydration.ts:416, 795-798).
struct HermesBackgroundProcess: Hashable, Sendable {

    /// The one-line headline, the way the desktop reads it.
    var title: String

    /// The process's output, folded the way the desktop folds it.
    var report: String

    /// Whether the process ended badly.
    var isFailure: Bool

    /// The gateway's `display_kind` that marks a background process.
    static let displayKind = "process_complete"

    /// Read a message and answer the background process it carries, if any.
    ///
    /// A message that is not a process completion carries none.
    init?(message: SessionMessage) {
        guard message.displayKind == Self.displayKind else { return nil }

        let metadata = message.displayMetadata ?? [:]
        title = Self.displayText(in: metadata) ?? Self.fallbackTitle()
        report = Self.body(from: message.resolvedText)
        isFailure = Self.looksFailed(title: title)
    }

    /// The title the gateway wrote for the process.
    ///
    /// The desktop reads `display_metadata.display_text` and falls back to a
    /// plain phrase (apps/desktop/src/lib/chat-messages/hydration.ts:304-308,
    /// 416-418).
    private static func displayText(in metadata: [String: FlexibleValue]) -> String? {
        guard let value = metadata["display_text"] else { return nil }
        let text = value.display
        return text.isEmpty ? nil : text
    }

    /// The phrase the desktop uses when the gateway wrote no title.
    private static func fallbackTitle() -> String {
        "背景程序已完成"
    }

    /// The process's output.
    ///
    /// The gateway wraps a process completion in an `[IMPORTANT: …]` block —
    /// one per process, with a batch header first. The desktop splits those
    /// blocks, drops the header and joins what is left
    /// (apps/desktop/src/lib/chat-messages/hydration.ts:360-390).
    private static func body(from content: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.marker) else {
            return trimmed
        }

        let blocks = splitBlocks(trimmed)
            .map { block -> String in
                var body = block
                if body.hasPrefix(Self.marker) {
                    body.removeFirst(Self.marker.count)
                }
                if body.hasSuffix("]") {
                    body.removeLast()
                }
                return clean(body)
            }
            // The batch header is not a process of its own.
            .filter { !isBatchHeader($0) }

        return blocks
            .filter { !$0.isEmpty }
            .joined(separator: Self.blankLine)
    }

    /// The marker the gateway wraps a process completion in.
    private static let marker = "[IMPORTANT: "

    /// A blank line, the separator between two blocks.
    private static let blankLine = "\n\n"

    /// Split the completion into one block per process.
    ///
    /// The split looks ahead: a break only starts a new block when the text
    /// after it opens with the marker. Splitting on every blank line instead
    /// would cut a process's own output — terminal output is full of blank
    /// lines — and lose everything after the first one. The desktop splits
    /// the same way (apps/desktop/src/lib/chat-messages/hydration.ts:366).
    private static func splitBlocks(_ content: String) -> [String] {
        var blocks: [String] = []
        var current = ""
        var index = content.startIndex

        while index < content.endIndex {
            if content[index...].hasPrefix(blankLine) {
                let after = content.index(index, offsetBy: blankLine.count)
                if after < content.endIndex, content[after...].hasPrefix(marker) {
                    blocks.append(current)
                    current = ""
                    index = after
                    continue
                }
            }
            current.append(content[index])
            index = content.index(after: index)
        }
        blocks.append(current)
        return blocks
    }

    /// The two cleanings the desktop applies to a block
    /// (apps/desktop/src/lib/chat-messages/hydration.ts:381-386).
    private static func clean(_ body: String) -> String {
        var result = body

        // A cron job's block carries its output after a marker.
        if result.hasPrefix("Cron job "), let range = result.range(of: "--- JOB OUTPUT ---\n") {
            result = String(result[range.upperBound...])
        }

        // The live-transcript footer is the agent's own trace, not the
        // process's output.
        if let range = result.range(of: "\nFull live transcript (complete tool/assistant trace): ") {
            result = String(result[..<range.lowerBound])
        }

        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The batch header the gateway puts in front of a group of processes.
    private static func isBatchHeader(_ block: String) -> Bool {
        guard let firstLine = block.split(separator: "\n").first else { return false }
        let text = firstLine.trimmingCharacters(in: .whitespaces)
        guard text.hasSuffix("background processes completed.") else { return false }
        let head = String(text.dropLast("background processes completed.".count)).trimmingCharacters(in: .whitespaces)
        return !head.isEmpty && head.allSatisfy { $0.isNumber }
    }

    /// Whether the process failed.
    ///
    /// The outcome is in the title — "Background Process Failed (exit 1): …".
    /// Only the title is read: the output of a successful process can contain
    /// any word at all, and colouring the whole report red because it
    /// mentioned an error would be wrong.
    private static func looksFailed(title: String) -> Bool {
        let text = title.lowercased()
        guard text.contains("failed") || text.contains("exit ") else { return false }
        // A non-zero exit code is a failure; a zero one is not.
        if let range = text.range(of: "exit ") {
            let rest = text[range.upperBound...].prefix { $0.isNumber || $0 == ")" }
            if let code = Int(rest.trimmingCharacters(in: CharacterSet(charactersIn: ")"))) {
                return code != 0
            }
        }
        return text.contains("failed")
    }
}
