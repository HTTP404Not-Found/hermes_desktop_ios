import Foundation

/// The `MEDIA:` tags the agent writes when it delivers a file.
///
/// The desktop's platform hint tells the model to hand a file over by writing
/// `MEDIA:/absolute/path/to/file` in its answer, and the desktop turns each tag
/// into a card with Download and preview buttons
/// (`apps/desktop/src/lib/chat-messages/parts.ts`). The phone asks for the
/// same hint — `session.create` with `source: "desktop"` — so it receives the
/// same tags; this is the port of the detector behind them.
enum MediaTags {

    /// The extensions a deliverable can have. Mirrors the desktop's
    /// `MEDIA_DELIVERY_EXTS`, which mirrors the gateway's own list, so both
    /// surfaces agree on which unquoted paths are files.
    static let extensions: [String] = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "svg",
        "mp4", "mov", "avi", "mkv", "webm", "3gp",
        "mp3", "m2a", "wav", "ogg", "opus", "m4a", "flac",
        "pdf", "docx", "doc", "odt", "rtf", "txt", "md", "epub",
        "xlsx", "xls", "ods", "csv", "tsv", "json", "xml", "yaml", "yml",
        "kmz", "kml", "geojson", "gpx",
        "pptx", "ppt", "odp", "key",
        "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "apk", "ipa",
        "html", "htm",
    ]

    /// Longest first, so the alternation never matches a shorter extension as
    /// the prefix of a longer one.
    private static let alternation = extensions
        .sorted { $0.count > $1.count }
        .joined(separator: "|")

    /// An unquoted path: it starts with a path anchor, may contain spaces, and
    /// ends on a known extension.
    private static let anchored =
        "(?:~/|/|[A-Za-z]:[/\\\\])\\S+?(?:[^\\S\\n]+\\S+?)*?\\.(?:\(alternation))(?=[\\s`\"'*_,;:)\\]}]|MEDIA:|$)"
    /// What the anchored branch misses: relative paths and unknown extensions.
    private static let bare = "[^\\s`\"]+"
    private static let value = "`[^`\\n]+`|\"[^\"\\n]+\"|'[^'\\n]+'|\(anchored)|\(bare)"

    /// A tag with a line to itself.
    private static let lineRegex = try! NSRegularExpression(
        pattern: "(^|\\n)[\\t ]*[`\"']?MEDIA:\\s*(\(value))[`\"']?[\\t ]*(\\n|$)"
    )
    /// A tag anywhere in the text.
    private static let tagRegex = try! NSRegularExpression(
        pattern: "[`\"']?MEDIA:\\s*(\(value))[`\"']?"
    )

    /// Every path a `MEDIA:` tag in `text` delivers, in order, without repeats.
    static func values(in text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for match in tagRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text),
                  let path = deliverable(String(text[range]))?.path,
                  seen.insert(path).inserted
            else { continue }
            result.append(path)
        }
        return result
    }

    /// `text` with every `MEDIA:` tag taken out, for the prose around the cards.
    static func stripping(_ text: String) -> String {
        var output = text
        for regex in [lineRegex, tagRegex] {
            let matches = regex.matches(in: output, range: NSRange(output.startIndex..., in: output))
            for match in matches.reversed() {
                // The line form captures what leads and trails the tag as well,
                // so its value is the second group.
                let valueGroup = regex === lineRegex ? 2 : 1
                guard let valueRange = Range(match.range(at: valueGroup), in: output),
                      let whole = Range(match.range, in: output),
                      let deliverable = deliverable(String(output[valueRange]))
                else { continue }

                if regex === lineRegex {
                    let lead = Range(match.range(at: 1), in: output).map { String(output[$0]) } ?? ""
                    let trailer = Range(match.range(at: 3), in: output).map { String(output[$0]) } ?? ""
                    // A tag with a line to itself leaves no blank line behind.
                    output.replaceSubrange(whole, with: (lead == "\n" && trailer == "\n") ? "\n" : lead + trailer)
                } else {
                    // Sentence punctuation that trailed the tag belongs to the prose.
                    output.replaceSubrange(whole, with: deliverable.punctuation)
                }
            }
        }
        return output
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The file name of a delivered path.
    static func name(of path: String) -> String {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
    }

    // MARK: - One capture

    private static func deliverable(_ value: String) -> (path: String, punctuation: String)? {
        let raw = value.trimmingCharacters(in: .whitespaces)
        let unquoted = unquote(raw)
        // Quotes are the escape hatch for odd names: nothing inside them is
        // sentence punctuation.
        if isQuoted(raw) {
            return isPlausible(unquoted) ? (unquoted, "") : nil
        }
        let split = splitTrailingPunctuation(unquoted)
        return isPlausible(split.path) ? split : nil
    }

    private static func isQuoted(_ value: String) -> Bool {
        guard let first = value.first, let last = value.last, first == last else { return false }
        return first == "\"" || first == "'" || first == "`"
    }

    private static func unquote(_ value: String) -> String {
        if isQuoted(value) {
            return String(value.dropFirst().dropLast())
        }
        // A trailing backtick or double quote is formatting residue; an
        // apostrophe is not (`john's.md`).
        if let last = value.last, last == "`" || last == "\"" {
            return String(value.dropLast())
        }
        return value
    }

    /// Split a bare capture into its path and the sentence punctuation that
    /// trailed it in prose (`open MEDIA:/tmp/a.pdf.`). Punctuation is only
    /// prose while what precedes it still names a path, so `MEDIA:...` is never
    /// split into a degenerate capture.
    private static func splitTrailingPunctuation(_ value: String) -> (path: String, punctuation: String) {
        var characters = Array(value)
        while let last = characters.last, ".,;:!?".contains(last) {
            characters.removeLast()
            guard isPlausible(String(characters)) else {
                characters.append(last)
                break
            }
        }
        return (String(characters), String(value.dropFirst(characters.count)))
    }

    /// Whether a capture can name a real file: a path separator, or a dot with
    /// content after it. Anything else — `...`, a lone quote, a bare word —
    /// stays prose, because a card for a non-path is worse than no card.
    private static func isPlausible(_ value: String) -> Bool {
        value.contains("/") || value.contains("\\")
            || value.range(of: "\\.[^.]", options: .regularExpression) != nil
    }
}
