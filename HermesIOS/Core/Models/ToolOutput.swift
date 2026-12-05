import Foundation

/// What a tool's result looks like once it is ready to show.
///
/// The gateway hands the result over in three different shapes, and the app
/// has to render all of them:
///
/// - a plain string — the common case;
/// - an object or an array — a tool that answers with data (`web_extract`
///   answers with `{results: [...]}`), which used to decode to nothing at all
///   and left the row blank;
/// - a string wrapped in the agent's `<untrusted_tool_result source="…">`
///   envelope, which is framing for the *model*, not for the reader.
enum ToolOutput {

    /// The payload of an `<untrusted_tool_result>` envelope, if there is one.
    ///
    /// The agent wraps the output of a tool that can return foreign content
    /// so the model cannot be talked into following instructions inside it.
    /// The reader wants the content, not the warning — the desktop strips the
    /// same envelope (`apps/desktop/src/app/artifacts/artifact-utils.ts`).
    static func untrustedPayload(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.range(of: "<untrusted_tool_result"),
              open.lowerBound == trimmed.startIndex,
              let close = trimmed.range(of: "</untrusted_tool_result>", options: .backwards),
              close.upperBound > open.upperBound
        else { return nil }

        let inner = trimmed[open.upperBound..<close.lowerBound]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // The envelope opens with a warning paragraph; the payload follows the
        // first blank line.
        guard let split = inner.range(of: "\n\n") else { return inner }
        return String(inner[split.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The text to show for a tool result.
    static func text(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            return untrustedPayload(text) ?? text
        case let number as NSNumber:
            return number.stringValue
        case let object as [String: Any]:
            return prettyJSON(object)
        case let array as [Any]:
            return prettyJSON(array)
        default:
            return nil
        }
    }

    /// A tool result that is a JSON document, rendered for reading.
    static func prettyJSON(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(
                  withJSONObject: value,
                  options: [.prettyPrinted, .sortedKeys]
              ),
              let text = String(data: data, encoding: .utf8)
        else { return String(describing: value) }
        return text
    }

    /// The headline of a structured tool result — what the collapsed row shows.
    ///
    /// A `web_extract` answers with a list of pages; the useful line is the
    /// page's title, not the whole JSON document.
    static func headline(_ value: Any?) -> String? {
        guard let object = value as? [String: Any] else { return nil }
        for key in ["title", "summary", "name", "message", "status", "path", "url"] {
            if let text = object[key] as? String, !text.isEmpty { return text }
        }
        if let results = object["results"] as? [[String: Any]],
           let first = results.first,
           let title = first["title"] as? String, !title.isEmpty {
            return title
        }
        return nil
    }

    /// The readable text of a tool result that is a document.
    ///
    /// The shapes the gateway answers with are known: a `content` or `text`
    /// field, a list of pages under `results`, a list of lines under `output`
    /// or `stdout`. Whatever they hold is joined for the transcript; a document
    /// with none of them keeps its JSON form.
    static func readableText(_ value: Any) -> String? {
        if let text = value as? String { return text }
        if let array = value as? [Any] {
            let parts = array.compactMap { item -> String? in
                if let text = item as? String { return text }
                if let object = item as? [String: Any] {
                    return headline(object) ?? readableText(object)
                }
                return nil
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }
        guard let object = value as? [String: Any] else { return nil }

        for key in ["content", "text", "stdout", "output", "message", "body", "result"] {
            if let text = object[key] as? String, !text.isEmpty { return text }
            if let nested = object[key] {
                if let text = readableText(nested) { return text }
            }
        }
        for key in ["results", "items", "pages", "files", "lines", "entries"] {
            if let nested = object[key], let text = readableText(nested) { return text }
        }
        return nil
    }
}
