import SwiftUI

/// A small block-level Markdown renderer for chat turns.
///
/// The desktop renders through `streamdown` + `shiki`. A phone gets a leaner
/// thing with the same grammar: fenced code, headings, bullets, quotes and
/// inline emphasis. Inline emphasis, code spans and links go through
/// `AttributedString(markdown:)`, which is the system parser.
struct MarkdownText: View {
    var source: String
    var font: Font = Typo.body
    var color: Color = Palette.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let language, let code):
                    CodeBlock(code: code, language: language)
                case .heading(let level, let text):
                    Text(attributed(text))
                        .font(headingFont(level))
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.top, level == 1 ? CGFloat(4) : CGFloat(0))
                case .bullet(let indent, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Circle()
                            .fill(Palette.textTertiary)
                            .frame(width: 3, height: 3)
                            .offset(y: -2)
                        Text(attributed(text))
                            .font(font)
                            .foregroundStyle(color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(indent) * 14)
                case .quote(let text):
                    HStack(alignment: .top, spacing: 9) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Palette.separatorStrong)
                            .frame(width: 2)
                        Text(attributed(text))
                            .font(font)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 2)
                case .paragraph(let text):
                    Text(attributed(text))
                        .font(font)
                        .foregroundStyle(color)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                case .math(let expression):
                    LaTeXDisplayView(expression: expression, font: font, color: color)
                case .divider:
                    Divider().overlay(Palette.separator)
                case .table(let table):
                    MarkdownTable(table: table)
                }
            }
        }
    }

    // MARK: - Parsing

    enum Block: Equatable {
        case code(String?, String)
        case heading(Int, String)
        case bullet(Int, String)
        case quote(String)
        case paragraph(String)
        case math(String)
        case divider
        case table(MarkdownTableModel)
    }

    private var blocks: [Block] {
        Self.parseBlocks(source)
    }

    /// The block stream of a message.
    ///
    /// The table grammar lives in `MarkdownTableParser`; the blocks around
    /// it are the phone's own block-level renderer.
    static func parseBlocks(_ source: String) -> [Block] {
        var result: [Block] = []
        var paragraph: [String] = []

        func flushParagraph() {
            let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                // A paragraph that is nothing but one math expression renders
                // with the math renderer, the way the desktop's KaTeX shows a
                // display equation (G8).
                if let expression = LaTeXMath.displayBlock(from: joined) {
                    result.append(.math(expression))
                } else {
                    result.append(.paragraph(joined))
                }
            }
            paragraph.removeAll()
        }

        var lines = source.components(separatedBy: .newlines)
        var index = 0
        while index < lines.count {
            let line = lines[index]

            // Fenced code
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                flushParagraph()
                let language = String(line.trimmingCharacters(in: .whitespaces).dropFirst(3))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                var code: [String] = []
                index += 1
                while index < lines.count {
                    let candidate = lines[index]
                    if candidate.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index += 1
                        break
                    }
                    code.append(candidate)
                    index += 1
                }
                result.append(.code(language.isEmpty ? nil : language, code.joined(separator: "\n")))
                continue
            }

            // Display math: a line opening with $$ collects until the closing
            // $$ (or the end); the renderer paints the expression itself (G8).
            let trimmedLine = line.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("$$") {
                flushParagraph()
                var mathLines: [String] = []
                let rest = String(trimmedLine.dropFirst(2))
                if rest.count >= 2 && rest.hasSuffix("$$") {
                    let inner = String(rest.dropFirst().dropLast(2))
                        .trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty {
                        result.append(.math(inner))
                    }
                    index += 1
                    continue
                }
                if !rest.isEmpty {
                    mathLines.append(rest)
                }
                index += 1
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    if candidate.count >= 2 && candidate.hasSuffix("$$") {
                        mathLines.append(String(candidate.dropLast(2)))
                        index += 1
                        break
                    }
                    mathLines.append(lines[index])
                    index += 1
                }
                let expression = mathLines.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !expression.isEmpty {
                    result.append(.math(expression))
                }
                continue
            }

            // Table
            if let parsed = MarkdownTableParser.parse(lines: lines, at: index) {
                flushParagraph()
                result.append(.table(parsed.table))
                index = parsed.nextIndex
                continue
            }

            // Heading
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }.count
                if hashes <= 3 {
                    flushParagraph()
                    let text = String(trimmed.dropFirst(hashes)).trimmingCharacters(in: .whitespaces)
                    result.append(.heading(hashes, text))
                    index += 1
                    continue
                }
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flushParagraph()
                result.append(.divider)
                index += 1
                continue
            }

            // Quote
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                result.append(.quote(text))
                index += 1
                continue
            }

            // Bullet
            let bulletMarkers = ["- ", "* ", "• "]
            if let marker = bulletMarkers.first(where: { trimmed.hasPrefix($0) }) {
                flushParagraph()
                let indent = max(0, (line.prefix(while: { $0 == " " }).count - 1) / 2)
                let text = String(trimmed.dropFirst(marker.count))
                result.append(.bullet(indent, text))
                index += 1
                continue
            }

            // Ordered list item
            if let dot = trimmed.firstIndex(of: "."),
               let number = Int(trimmed[trimmed.startIndex..<dot]),
               trimmed.index(after: dot) < trimmed.endIndex,
               trimmed[trimmed.index(after: dot)] == " " {
                flushParagraph()
                let text = String(trimmed[trimmed.index(dot, offsetBy: 2)...])
                result.append(.bullet(0, "\(number). \(text)"))
                index += 1
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
            } else {
                paragraph.append(line)
            }
            index += 1
        }
        flushParagraph()
        return result
    }

    // MARK: - Rendering helpers

    private func attributed(_ text: String) -> AttributedString {
        // Inline math ($…$ inside a sentence) goes through the string-level
        // approximation first — display equations get the renderer, inline
        // ones get Unicode, so the sentence keeps flowing as text (G8).
        MarkdownInline.attributed(LaTeXMath.transformInline(text))
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return Typo.displaySM
        case 2: return Typo.section
        default: return Typo.ui.weight(.semibold)
        }
    }
}
