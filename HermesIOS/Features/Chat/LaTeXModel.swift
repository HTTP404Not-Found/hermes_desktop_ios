import Foundation

/// The math subset the phone renders (G8).
///
/// The desktop paints LaTeX through KaTeX (a JavaScript library) in
/// markdown-text.tsx. A phone has no JavaScript engine and the port forbids
/// third-party dependencies, so this file is the phone's own answer: a parser
/// for the constructs that actually show up in chat — fractions, roots,
/// super/subscripts, Greek letters and the operator symbols — plus a string
/// level approximation used for math that sits inline in a sentence.
///
/// Display equations (a paragraph that is one expression, or a $$…$$ block)
/// go to LaTeXRenderer's views; inline math inside a sentence becomes its
/// Unicode approximation, so text keeps flowing and stays selectable.
///
/// Everything here is Foundation-only, so the host can compile and probe it
/// (scripts/probe-latex.swift).
enum LaTeXMath {

    // MARK: - Symbols

    /// Command name → the Unicode the renderer paints. The set covers the
    /// symbols chat math actually uses; an unknown command falls back to its
    /// name without the backslash.
    static let symbols: [String: String] = [
        // Greek, lower
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "rho": "ρ", "sigma": "σ", "varsigma": "ς", "tau": "τ",
        "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ",
        "omega": "ω",
        // Greek, upper
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ",
        "Omega": "Ω",
        // Operators and relations
        "times": "×", "cdot": "·", "pm": "±", "mp": "∓", "div": "÷",
        "neq": "≠", "ne": "≠", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥",
        "approx": "≈", "cong": "≅", "equiv": "≡", "sim": "∼", "simeq": "≃",
        "propto": "∝", "ll": "≪", "gg": "≫", "perp": "⊥", "parallel": "∥",
        "mid": "∣", "nmid": "∤",
        "rightarrow": "→", "to": "→", "leftarrow": "←", "gets": "←",
        "leftrightarrow": "↔", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "Leftrightarrow": "⇔", "iff": "⟺", "mapsto": "↦",
        "in": "∈", "notin": "∉", "ni": "∋",
        "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "cup": "∪", "cap": "∩", "setminus": "∖", "emptyset": "∅",
        "varnothing": "∅",
        "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬",
        "therefore": "∴", "because": "∵",
        "sum": "∑", "prod": "∏", "int": "∫", "oint": "∮",
        "partial": "∂", "nabla": "∇", "infty": "∞",
        "angle": "∠", "triangle": "△", "degree": "°", "prime": "′",
        "ldots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
        "aleph": "ℵ", "ell": "ℓ", "hbar": "ℏ", "Re": "ℜ", "Im": "ℑ",
        "star": "⋆", "bullet": "•", "dagger": "†", "ddag": "‡",
    ]

    /// Characters a super/subscript can be flattened into. Anything else
    /// keeps the linear ^(…)/_(…) form instead of a fake character.
    private static let superscriptCharacters: [Character: String] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶",
        "7": "⁷", "8": "⁸", "9": "⁹", "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽",
        ")": "⁾", "n": "ⁿ", "i": "ⁱ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ",
        "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ", "k": "ᵏ", "l": "ˡ",
        "m": "ᵐ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ",
        "v": "ᵛ", "w": "ʷ", "x": "ˣ",
    ]
    private static let subscriptCharacters: [Character: String] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆",
        "7": "₇", "8": "₈", "9": "₉", "+": "₊", "-": "₋", "=": "₌", "(": "₍",
        ")": "₎", "a": "ₐ", "e": "ₑ", "o": "ₒ", "x": "ₓ", "h": "ₕ", "k": "ₖ",
        "l": "ₗ", "m": "ₘ", "n": "ₙ", "p": "ₚ", "s": "ₛ", "t": "ₜ", "i": "ᵢ",
    ]

    /// Commands that stand for their own literal (and the spacing commands
    /// that stand for nothing).
    private static let escapeLiterals: [Character: String] = [
        "%": "%", "&": "&", "_": "_", "{": "{", "}": "}", "#": "#", "$": "$",
        ",": " ", ";": " ", ":": " ", "!": "", " ": " ",
    ]

    // MARK: - Element tree

    /// One renderable piece of a display equation. The renderer paints each
    /// with its own view; `flattenString` turns a tree into the string its
    /// parts would read as.
    indirect enum LaTeXElement: Equatable {
        case text(String)
        case symbol(String)
        case fraction([LaTeXElement], [LaTeXElement])
        case sqrt([LaTeXElement])
        case superscript([LaTeXElement], [LaTeXElement])
        case subscripted([LaTeXElement], [LaTeXElement])
    }

    /// The string a tree would read as. Used for \text{} contents and by the
    /// probe's assertions.
    static func flattenString(_ elements: [LaTeXElement]) -> String {
        var result = ""
        for element in elements {
            switch element {
            case .text(let run):
                result += run
            case .symbol(let symbol):
                result += symbol
            case .fraction(let numerator, let denominator):
                result += "(" + flattenString(numerator) + ")/(" + flattenString(denominator) + ")"
            case .sqrt(let root):
                result += "√(" + flattenString(root) + ")"
            case .superscript(let base, let exponent):
                result += flattenString(base) + "^(" + flattenString(exponent) + ")"
            case .subscripted(let base, let exponent):
                result += flattenString(base) + "_(" + flattenString(exponent) + ")"
            }
        }
        return result
    }

    // MARK: - Display parsing

    private indirect enum Token: Equatable {
        case command(String)
        case escape(String)
        case character(Character)
        case openBrace
        case closeBrace
        case caret
        case underscore
        case space
    }

    private static func tokenize(_ expression: String) -> [Token] {
        var tokens: [Token] = []
        let characters = Array(expression)
        var index = 0
        while index < characters.count {
            let ch = characters[index]
            if ch == "\\" {
                var name = ""
                var cursor = index + 1
                while cursor < characters.count, characters[cursor].isLetter {
                    name.append(characters[cursor])
                    cursor += 1
                }
                if name.isEmpty {
                    if cursor < characters.count {
                        let next = characters[cursor]
                        tokens.append(.escape(escapeLiterals[next] ?? String(next)))
                        index = cursor + 1
                        continue
                    }
                    index = cursor
                    continue
                }
                tokens.append(.command(name))
                index = cursor
                continue
            }
            if ch == "{" { tokens.append(.openBrace); index += 1; continue }
            if ch == "}" { tokens.append(.closeBrace); index += 1; continue }
            if ch == "^" { tokens.append(.caret); index += 1; continue }
            if ch == "_" { tokens.append(.underscore); index += 1; continue }
            if ch == " " || ch == "\n" || ch == "\t" { tokens.append(.space); index += 1; continue }
            tokens.append(.character(ch))
            index += 1
        }
        return tokens
    }

    /// Parse one display expression into its renderable elements.
    static func parseElements(_ expression: String) -> [LaTeXElement] {
        var parser = ElementParser(tokens: tokenize(expression))
        return parser.parseSequence(stopsAtBrace: false)
    }

    private struct ElementParser {
        let tokens: [Token]
        var position = 0

        /// Parse until the end (top level) or until the group's closing
        /// brace, which it consumes. The pending run is local to one frame,
        /// so a nested group can never eat the base a script attaches to.
        mutating func parseSequence(stopsAtBrace: Bool) -> [LaTeXElement] {
            var output: [LaTeXElement] = []
            var pending: [Character] = []
            while position < tokens.count {
                let token = tokens[position]
                switch token {
                case .closeBrace:
                    position += 1
                    if stopsAtBrace {
                        flushPending(&pending, into: &output)
                        return output
                    }
                case .openBrace:
                    position += 1
                    output.append(contentsOf: parseSequence(stopsAtBrace: true))
                case .command(let name):
                    position += 1
                    parseCommand(name, into: &output, pending: &pending)
                case .caret:
                    position += 1
                    attachExponent(parseGroup(), superscript: true, into: &output, pending: &pending)
                case .underscore:
                    position += 1
                    attachExponent(parseGroup(), superscript: false, into: &output, pending: &pending)
                case .escape(let literal):
                    position += 1
                    pending.append(contentsOf: literal)
                case .character(let ch):
                    position += 1
                    pending.append(ch)
                case .space:
                    position += 1
                    pending.append(" ")
                }
            }
            flushPending(&pending, into: &output)
            return output
        }

        mutating func parseCommand(_ name: String, into output: inout [LaTeXElement], pending: inout [Character]) {
            if name == "frac" || name == "dfrac" || name == "tfrac" {
                let numerator = parseGroup()
                let denominator = parseGroup()
                flushPending(&pending, into: &output)
                output.append(.fraction(numerator, denominator))
                return
            }
            if name == "sqrt" {
                let root = parseGroup()
                flushPending(&pending, into: &output)
                output.append(.sqrt(root))
                return
            }
            if name == "text" || name == "mathrm" || name == "mathit" || name == "mbox" {
                let group = parseGroup()
                flushPending(&pending, into: &output)
                output.append(.text(flattenString(group)))
                return
            }
            if name == "left" || name == "right" || name == "displaystyle"
                || name == "limits" || name == "big" || name == "Big"
                || name == "bigg" || name == "Bigg" {
                // Structural noise: the delimiter itself follows as its own
                // token and is painted as-is.
                return
            }
            if let symbol = symbols[name] {
                flushPending(&pending, into: &output)
                output.append(.symbol(symbol))
                return
            }
            flushPending(&pending, into: &output)
            output.append(.text(name))
        }

        mutating func parseGroup() -> [LaTeXElement] {
            guard position < tokens.count else { return [] }
            if tokens[position] == .openBrace {
                position += 1
                return parseSequence(stopsAtBrace: true)
            }
            // \frac12 style: a single token is its own group.
            return [parseSingleAtom()]
        }

        mutating func parseSingleAtom() -> LaTeXElement {
            guard position < tokens.count else { return .text("") }
            let token = tokens[position]
            position += 1
            switch token {
            case .command(let name):
                if let symbol = symbols[name] { return .symbol(symbol) }
                return .text(name)
            case .escape(let literal):
                return .text(literal)
            case .character(let ch):
                return .text(String(ch))
            case .space:
                return .text(" ")
            case .openBrace, .closeBrace, .caret, .underscore:
                return .text("")
            }
        }

        mutating func flushPending(_ pending: inout [Character], into output: inout [LaTeXElement]) {
            guard !pending.isEmpty else { return }
            output.append(.text(String(pending)))
            pending.removeAll()
        }

        mutating func attachExponent(_ exponent: [LaTeXElement], superscript: Bool, into output: inout [LaTeXElement], pending: inout [Character]) {
            // Prefer real super/subscript characters when every part of the
            // exponent has one (x^2 → x²).
            if let scripted = LaTeXMath.scriptCharacters(
                for: flattenString(exponent), superscript: superscript
            ) {
                flushPending(&pending, into: &output)
                if let last = output.indices.last {
                    switch output[last] {
                    case .text(let run):
                        output[last] = .text(run + scripted)
                        return
                    case .symbol(let symbol):
                        output[last] = .text(symbol + scripted)
                        return
                    default:
                        break
                    }
                }
                output.append(.text(scripted))
                return
            }
            // Structural exponents keep their own raised view; the base may
            // still be in the pending run, so flush it first.
            flushPending(&pending, into: &output)
            if output.isEmpty {
                output.append(superscript
                    ? .superscript([], exponent)
                    : .subscripted([], exponent))
                return
            }
            let base = output.removeLast()
            output.append(superscript
                ? .superscript([base], exponent)
                : .subscripted([base], exponent))
        }
    }

    /// The script characters for a whole string, or nil when any character
    /// lacks one (the caller then keeps the linear form).
    private static func scriptCharacters(for text: String, superscript: Bool) -> String? {
        var result = ""
        for ch in text {
            if ch == " " { return nil }
            if superscript, let mapped = superscriptCharacters[ch] {
                result.append(mapped)
                continue
            }
            if !superscript, let mapped = subscriptCharacters[ch] {
                result.append(mapped)
                continue
            }
            return nil
        }
        return result
    }

    // MARK: - Inline approximation

    /// The string-level approximation for math inside a sentence: symbols and
    /// flattenable scripts become Unicode; structural pieces (\\frac,
    /// \\sqrt) become their linear form. Never fails — worst case it echoes
    /// the input.
    static func inlineApproximation(_ latex: String) -> String {
        var result = ""
        let characters = Array(latex)
        var index = 0
        while index < characters.count {
            let ch = characters[index]
            if ch == "\\" {
                var name = ""
                var cursor = index + 1
                while cursor < characters.count, characters[cursor].isLetter {
                    name.append(characters[cursor])
                    cursor += 1
                }
                if name.isEmpty {
                    if cursor < characters.count {
                        result += escapeLiterals[characters[cursor]] ?? String(characters[cursor])
                        index = cursor + 1
                        continue
                    }
                    index = cursor
                    continue
                }
                index = cursor
                if name == "frac" || name == "dfrac" || name == "tfrac" {
                    let numerator = readGroupChars(characters, &index)
                    let denominator = readGroupChars(characters, &index)
                    result += "(" + inlineApproximation(numerator) + ")/("
                        + inlineApproximation(denominator) + ")"
                    continue
                }
                if name == "sqrt" {
                    let root = readGroupChars(characters, &index)
                    result += "√(" + inlineApproximation(root) + ")"
                    continue
                }
                if name == "text" || name == "mathrm" || name == "mathit" || name == "mbox" {
                    result += readGroupChars(characters, &index)
                    continue
                }
                if name == "left" || name == "right" { continue }
                if let symbol = symbols[name] {
                    result += symbol
                    continue
                }
                result += name
                continue
            }
            if ch == "^" || ch == "_" {
                let isSuperscript = ch == "^"
                index += 1
                let exponent = readGroupChars(characters, &index)
                let approximation = inlineApproximation(exponent)
                if let scripted = scriptCharacters(for: approximation, superscript: isSuperscript) {
                    result += scripted
                } else {
                    result += isSuperscript ? "^(" + approximation + ")"
                                            : "_(" + approximation + ")"
                }
                continue
            }
            if ch == "{" || ch == "}" {
                index += 1
                continue
            }
            result.append(ch)
            index += 1
        }
        return result
    }

    /// One {…} group (or one token) of raw characters, for the inline path.
    private static func readGroupChars(_ characters: [Character], _ index: inout Int) -> String {
        guard index < characters.count else { return "" }
        if characters[index] == "{" {
            index += 1
            var depth = 1
            var collected = ""
            while index < characters.count {
                let ch = characters[index]
                if ch == "{" { depth += 1 }
                if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        index += 1
                        break
                    }
                }
                collected.append(ch)
                index += 1
            }
            return collected
        }
        if characters[index] == "\\" {
            var name = ""
            var cursor = index + 1
            while cursor < characters.count, characters[cursor].isLetter {
                name.append(characters[cursor])
                cursor += 1
            }
            if name.isEmpty {
                guard cursor < characters.count else {
                    index = cursor
                    return ""
                }
                let literal = escapeLiterals[characters[cursor]] ?? String(characters[cursor])
                index = cursor + 1
                return literal
            }
            index = cursor
            return "\\" + name
        }
        let ch = characters[index]
        index += 1
        return String(ch)
    }

    /// Replace the $…$ segments of one line of text with their approximation,
    /// leaving code spans and \\$ escapes alone. Used before the inline
    /// markdown pass so a sentence with math keeps flowing as text.
    static func transformInline(_ text: String) -> String {
        guard text.contains("$") else { return text }
        var result = ""
        let characters = Array(text)
        var index = 0
        var inCodeSpan = false
        while index < characters.count {
            let ch = characters[index]
            if ch == "`" {
                inCodeSpan.toggle()
                result.append(ch)
                index += 1
                continue
            }
            if ch == "\\" {
                // An escape: copy the backslash and what it escapes; the
                // markdown pass turns an escaped dollar into a literal one.
                result.append(ch)
                index += 1
                if index < characters.count {
                    result.append(characters[index])
                    index += 1
                }
                continue
            }
            if ch == "$" && !inCodeSpan {
                let next = index + 1
                if next < characters.count,
                   characters[next] != " ",
                   characters[next] != "$",
                   let close = closingDollarIndex(characters, from: next),
                   close > next {
                    let inner = String(characters[next..<close])
                    result += inlineApproximation(inner)
                    index = close + 1
                    continue
                }
                result.append(ch)
                index += 1
                continue
            }
            result.append(ch)
            index += 1
        }
        return result
    }

    /// The closing $ of an inline segment: preceded by a non-space and not
    /// followed by a digit (the digit rule keeps "\\$5 and \\$6" literal).
    private static func closingDollarIndex(_ characters: [Character], from start: Int) -> Int? {
        var index = start
        while index < characters.count {
            if characters[index] == "$" {
                let precededBySpace = index > 0 && characters[index - 1] == " "
                let followedByDigit = index + 1 < characters.count && characters[index + 1].isNumber
                if !precededBySpace && !followedByDigit {
                    return index
                }
            }
            index += 1
        }
        return nil
    }

    // MARK: - Display detection

    /// Whether one paragraph is nothing but a single math expression
    /// ($$…$$ or $…$), and if so its inner text.
    static func displayBlock(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$"), trimmed.count > 4 {
            let inner = String(trimmed.dropFirst(2).dropLast(2))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? nil : inner
        }
        if trimmed.hasPrefix("$"), trimmed.hasSuffix("$"), trimmed.count > 2,
           !trimmed.hasPrefix("$$") {
            let inner = String(trimmed.dropFirst().dropLast())
            guard !inner.contains("$") else { return nil }
            let trimmedInner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmedInner.isEmpty ? nil : trimmedInner
        }
        return nil
    }
}
