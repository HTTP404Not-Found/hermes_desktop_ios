import Foundation

// MARK: - Model display

/// The desktop's model-id display rules, ported from
/// apps/desktop/src/lib/model-status-label.ts, so the phone and the desktop
/// never disagree about what a model is called: the provider prefix comes
/// off, the name is title-cased with each vendor's own spelling, and the
/// trailing variant ("…-flash") or quant ("…-Q4_K_XL") splits into a grayed
/// tag instead of collapsing two distinct ids into one name.
enum ModelDisplay {
    /// Strip the provider prefix and normalize for display.
    static func baseId(_ model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespaces)
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[trimmed.index(after: slash)...])
        }
        return trimmed
    }

    /// Canonical provider labels shared with the desktop, so a session on
    /// "xai-oauth" never reads as the plain "xai" key path and an internal
    /// route name never reaches user-facing copy.
    static let providerDisplayNames: [String: String] = [
        "anthropic": "Anthropic Account",
        "claude-code": "Anthropic OAuth: Required Extra Usage Credits to Use Subscription",
        "minimax-oauth": "MiniMax",
        "nous": "Nous Portal",
        "openai-codex": "ChatGPT or Codex Subscription",
        "qwen-oauth": "Qwen Code",
        "xai": "xAI",
        "xai-oauth": "xAI Grok",
    ]

    static func providerDisplayName(_ provider: String) -> String {
        let trimmed = provider.trimmingCharacters(in: .whitespaces)
        return providerDisplayNames[trimmed.lowercased()] ?? trimmed
    }

    // MARK: - Reasoning effort

    /// The levels the gateway accepts for config.set key "reasoning"
    /// (hermes_constants.parse_reasoning_effort): "none" turns thinking off,
    /// the rest set the effort. The gateway refuses an empty value, so
    /// "inherit the default" is the absence of a per-session override, not a
    /// level that can be written — the phone lists exactly these levels.
    static let reasoningLevels: [(effort: String, label: String)] = [
        ("none", "關閉"),
        ("minimal", "最小"),
        ("low", "低"),
        ("medium", "中"),
        ("high", "高"),
        ("xhigh", "極高"),
        ("max", "最高"),
        ("ultra", "超級"),
    ]

    static func effortLabel(_ effort: String) -> String {
        let normalized = effort.trimmingCharacters(in: .whitespaces).lowercased()
        return reasoningLevels.first { $0.effort == normalized }?.label ?? effort
    }

    // MARK: - Name prettifying

    /// Trailing model-id variants that render as a grayed tag beside the name
    /// (e.g. "Opus 4.8" + "Fast") rather than collapsing two distinct ids to
    /// the same display name.
    private static let variantSuffixes: [(suffix: String, tag: String)] = [
        ("-fast", "Fast"),
        ("-flash", "Flash"),
        ("-thinking", "Thinking"),
        ("-preview", "Preview"),
        ("-latest", "Latest"),
    ]

    /// Vendors write their own names in casing the model id does not carry.
    /// Applied AFTER title-casing, whole-word and case-sensitive — the
    /// desktop's VENDOR_CASING list exactly.
    private static let vendorCasing: [(word: String, replacement: String)] = [
        ("Deepseek", "DeepSeek"),
        ("Glm", "GLM"),
        ("Minimax", "MiniMax"),
        ("Openai", "OpenAI"),
        ("Ernie", "ERNIE"),
        ("Mimo", "MiMo"),
        ("Bge", "BGE"),
        ("Vl", "VL"),
        ("It", "IT"),
        ("Fp8", "FP8"),
        ("Ai", "AI"),
    ]

    /// Parameter counts and active-parameter counts: vendors write 8B, 235B,
    /// A22B — never 8b. Matched after title-casing (so the token reads "8b"
    /// or "A3b"), case-insensitively.
    private static let parameterCount = try! NSRegularExpression(
        pattern: #"\b(a?)(\d+(?:\.\d+)?)b\b"#, options: [.caseInsensitive])

    /// The quant suffix a local build carries ("…-Q4_K_XL", "…-UD-Q8_0",
    /// "…-F16"), split off in either order beside the variant.
    private static let quantSuffix = try! NSRegularExpression(
        pattern: #"-(?:UD-)?(Q\d(?:_[A-Z0-9]+)*|IQ\d(?:_[A-Z0-9]+)*|F16|BF16)$"#,
        options: [.caseInsensitive])

    /// The regex engine over a Swift string. Replacements run in reverse so
    /// earlier ranges stay valid while the mutable string is edited.
    private static func replacing(_ pattern: NSRegularExpression, in text: String,
                                  transform: (NSTextCheckingResult, String) -> String) -> String {
        let source = text as NSString
        let matches = pattern.matches(in: text, options: [], range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            mutable.replaceCharacters(in: match.range, with: transform(match, text))
        }
        return mutable as String
    }

    private static func firstMatch(_ pattern: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        pattern.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text))
    }

    private static func group(_ match: NSTextCheckingResult, at index: Int, in text: String) -> String {
        let range = match.range(at: index)
        guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return "" }
        return String(text[swiftRange])
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    /// Uppercase the first character of each word — the desktop's titleCase,
    /// hand-written so the word-boundary rule stays identical for ASCII ids.
    private static func titleCase(_ text: String) -> String {
        var output = ""
        var previousIsWord = false
        for character in text {
            let isWord = isWordCharacter(character)
            if isWord, !previousIsWord {
                output.append(Character(character.uppercased()))
            } else {
                output.append(character)
            }
            previousIsWord = isWord
        }
        return output.trimmingCharacters(in: .whitespaces)
    }

    /// Whole-word, case-sensitive vendor spelling fixes, applied after
    /// title-casing: "Glm 5.2" reads as "GLM 5.2", and a longer token that
    /// merely contains the word is never touched.
    private static func applyVendorCasing(_ text: String) -> String {
        var cased = replacing(parameterCount, in: text) { match, source in
            let prefix = group(match, at: 1, in: source)
            let size = group(match, at: 2, in: source)
            return prefix.uppercased() + size + "B"
        }
        for (word, replacement) in vendorCasing {
            cased = replaceWholeWord(cased, word: word, with: replacement)
        }
        return cased
    }

    private static func replaceWholeWord(_ text: String, word: String, with replacement: String) -> String {
        guard text.contains(word) else { return text }
        var output = ""
        var cursor = text.startIndex
        while cursor < text.endIndex {
            guard let found = text.range(of: word, range: cursor..<text.endIndex) else {
                output.append(contentsOf: text[cursor...])
                break
            }
            let beforeIsWord = found.lowerBound > text.startIndex
                && isWordCharacter(text[text.index(before: found.lowerBound)])
            let afterIsWord = found.upperBound < text.endIndex
                && isWordCharacter(text[found.upperBound])
            output.append(contentsOf: text[cursor..<found.lowerBound])
            if beforeIsWord || afterIsWord {
                output.append(contentsOf: text[found])
            } else {
                output.append(replacement)
            }
            cursor = found.upperBound
        }
        return output
    }

    /// The desktop's prettifyBase: Anthropic ids spell the version with
    /// hyphens ("haiku-4-5" reads as "Haiku 4.5"), GPT ids keep their shape
    /// behind a fixed prefix, Gemini ids get the brand word back, and
    /// everything else is title-cased with hyphens as spaces.
    private static func prettifyBase(_ base: String) -> String {
        if hasPrefixCaseInsensitive(base, "claude-") {
            let stripped = String(base.dropFirst("claude-".count))
            let dotted = replaceDigitHyphenDigit(stripped)
            return applyVendorCasing(titleCase(dotted.replacingOccurrences(of: "-", with: " ")))
        }
        if hasPrefixCaseInsensitive(base, "gpt-") {
            return "GPT-" + String(base.dropFirst("gpt-".count))
        }
        if hasPrefixCaseInsensitive(base, "gemini-") {
            let stripped = String(base.dropFirst("gemini-".count))
                .replacingOccurrences(of: "-", with: " ")
            return applyVendorCasing(titleCase("Gemini " + stripped))
        }
        return applyVendorCasing(titleCase(base.replacingOccurrences(of: "-", with: " ")))
    }

    private static func hasPrefixCaseInsensitive(_ text: String, _ prefix: String) -> Bool {
        guard let range = text.range(of: prefix, options: .caseInsensitive) else { return false }
        return range.lowerBound == text.startIndex
    }

    /// The claude- branch's digit rule: only hyphens between two digits
    /// become dots, so "haiku-4-5" carries its version as "4.5".
    private static func replaceDigitHyphenDigit(_ text: String) -> String {
        let characters = Array(text)
        var output = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character.isNumber,
               index + 2 < characters.count,
               characters[index + 1] == "-",
               characters[index + 2].isNumber {
                output.append(character)
                output.append(".")
                index += 2
            } else {
                output.append(character)
                index += 1
            }
        }
        return output
    }

    /// Split the trailing variant ("…-flash") and quant ("…-Q4_K_XL") a local
    /// id can carry — in EITHER order: "…-flash-Q4_K_XL" and "…-Q4_K_XL-flash"
    /// are the same model, and one decomposition feeds both the picker rows
    /// and the toolbar label so the two screens can never disagree.
    private static func splitTrailingTags(_ base: String) -> (base: String, variant: String, quant: String) {
        var base = base
        var variant = ""
        var quant = ""
        while true {
            var progress = false
            if variant.isEmpty {
                for (suffix, tag) in variantSuffixes where base.lowercased().hasSuffix(suffix) {
                    variant = tag
                    base = String(base.dropLast(suffix.count))
                    progress = true
                    break
                }
            }
            if quant.isEmpty, let match = firstMatch(quantSuffix, in: base) {
                let captured = group(match, at: 1, in: base)
                quant = captured.split(separator: "_").first.map(String.init)?.uppercased() ?? ""
                let source = base as NSString
                base = source.replacingCharacters(in: match.range(at: 0), with: "")
                // Instruct/chat markers are noise once a quant confirmed a
                // local build.
                base = stripInstructChatSuffix(base)
                progress = true
            }
            if !progress { break }
        }
        return (base, variant, quant)
    }

    /// The "-instruct"/"-chat" markers, with or without the 4-digit date tail
    /// ("-instruct-2025") that goes with its marker.
    private static func stripInstructChatSuffix(_ text: String) -> String {
        let lower = text.lowercased()
        for suffix in ["-instruct", "-chat"] where lower.hasSuffix(suffix) {
            return String(text.dropLast(suffix.count))
        }
        let characters = Array(lower)
        guard characters.count >= 6,
              characters[characters.count - 5] == "-",
              characters.suffix(4).allSatisfy({ $0.isNumber }) else { return text }
        let withoutDate = String(characters.dropLast(5))
        for suffix in ["-instruct", "-chat"] where withoutDate.hasSuffix(suffix) {
            return String(text.dropLast(5 + suffix.count))
        }
        return text
    }

    /// Split a model id into a clean display name plus an optional grayed
    /// variant tag, so distinct ids (e.g. "…-4.8" vs "…-4.8-fast") don't
    /// collapse into the same name.
    static func displayParts(_ model: String) -> (name: String, tag: String) {
        let split = splitTrailingTags(baseId(model))
        var base = split.base
        var tags = [split.variant, split.quant].filter { !$0.isEmpty }

        // Anthropic's "[1m]" route suffix selects the 1M-context window — a
        // variant of the same model, so it renders as a tag ("Sonnet 5" plus
        // "1M") rather than raw brackets that read like an ANSI escape.
        if base.hasSuffix("]"), let bracket = base.lastIndex(of: "[") {
            let inner = String(base[base.index(after: bracket)..<base.index(before: base.endIndex)])
            let unit = String(inner.suffix(1)).lowercased()
            let digits = String(inner.dropLast())
            if (unit == "m" || unit == "k"), !digits.isEmpty, digits.allSatisfy({ $0.isNumber }) {
                tags.append(inner.uppercased())
                base = String(base[base.startIndex..<bracket])
            }
        }

        // Drop a trailing date-pin ("…-20251101") — snapshot noise, not a name.
        base = stripDatePin(base)

        let trimmed = model.trimmingCharacters(in: .whitespaces)
        let name = prettifyBase(base)
        return (name.isEmpty ? (trimmed.isEmpty ? "No model" : trimmed) : name,
                tags.joined(separator: " "))
    }

    private static func stripDatePin(_ text: String) -> String {
        let characters = Array(text)
        guard characters.count >= 9,
              characters[characters.count - 9] == "-",
              characters.suffix(8).allSatisfy({ $0.isNumber }) else { return text }
        return String(characters.dropLast(9))
    }

    /// Friendly one-line model name for menus and the status bar. The variant
    /// tag is part of the name: "…-4.8" vs "…-4.8-thinking" must never
    /// collapse to the same label on any surface.
    static func displayName(_ model: String) -> String {
        let parts = displayParts(model)
        return parts.tag.isEmpty ? parts.name : parts.name + " " + parts.tag
    }
}
