import SwiftUI

// MARK: - Table model

/// A cell's horizontal alignment, taken from the delimiter row of a GFM pipe
/// table.
enum MarkdownTableAlignment: Equatable {
    /// `:---` — and a plain `---`, which has no explicit alignment.
    case left
    /// `:---:`
    case center
    /// `---:`
    case right
}

/// A parsed GFM pipe table.
///
/// The desktop hands the whole message to remark-gfm; the phone walks the
/// lines itself, so a table arrives here already split into cells.
struct MarkdownTableModel: Equatable {
    /// Alignment per column, in column order.
    var alignments: [MarkdownTableAlignment]
    /// The header row's cells.
    var header: [String]
    /// The body rows, each normalised to the column count.
    var rows: [[String]]
}

// MARK: - Parsing

/// A pure GFM pipe-table parser.
///
/// Nothing here touches SwiftUI or the file system — the grammar is plain
/// functions over strings, so it can be exercised on its own.
///
/// The grammar follows GitHub's:
/// - a table opens on a line with a pipe whose next line is a delimiter row;
/// - a delimiter cell is dashes only (at least three of them), optionally
///   wrapped in colons that pick the alignment;
/// - a body row is any following line that carries a pipe; a blank line or a
///   line without one ends the table.
enum MarkdownTableParser {

    /// Parse the table that starts at `lines[index]`.
    ///
    /// Returns the table and the index of the first line after it, or `nil`
    /// when the line does not open a table.
    static func parse(lines: [String], at index: Int) -> (table: MarkdownTableModel, nextIndex: Int)? {
        guard index + 1 < lines.count else { return nil }

        let headerLine = lines[index]
        guard headerLine.contains("|") else { return nil }

        let delimiterLine = lines[index + 1]
        guard delimiterLine.contains("|"),
              let alignments = alignments(fromDelimiterRow: delimiterLine) else { return nil }

        let columnCount = alignments.count
        guard columnCount > 0 else { return nil }

        var rows: [[String]] = []
        var cursor = index + 2
        while cursor < lines.count {
            let line = lines[cursor]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || !trimmed.contains("|") { break }
            rows.append(normalise(splitCells(line), to: columnCount))
            cursor += 1
        }

        let table = MarkdownTableModel(
            alignments: alignments,
            header: normalise(splitCells(headerLine), to: columnCount),
            rows: rows
        )
        return (table, cursor)
    }

    /// The delimiter row fixes the column count and each column's alignment.
    ///
    /// A cell is legal when it is dashes only — at least one of them — with
    /// an optional colon on either side for the alignment.
    static func alignments(fromDelimiterRow line: String) -> [MarkdownTableAlignment]? {
        let cells = splitCells(line)
        guard !cells.isEmpty else { return nil }

        var alignments: [MarkdownTableAlignment] = []
        alignments.reserveCapacity(cells.count)

        for cell in cells {
            var text = cell.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }

            var leadingColon = false
            var trailingColon = false
            if text.hasPrefix(":") {
                leadingColon = true
                text.removeFirst()
            }
            if text.hasSuffix(":") {
                trailingColon = true
                text.removeLast()
            }

            let dashes = text.reduce(into: 0) { count, character in
                if character == "-" { count += 1 }
            }
            // One dash is enough: the GFM delimiter row only asks for hyphens
            // and optional alignment colons, and models routinely write
            // |--|--| — a three-dash floor turned their tables into raw pipe
            // text on the phone.
            guard dashes >= 1, dashes == text.count else { return nil }

            if leadingColon && trailingColon {
                alignments.append(.center)
            } else if trailingColon {
                alignments.append(.right)
            } else {
                alignments.append(.left)
            }
        }

        return alignments
    }

    /// Split one row into its cells.
    ///
    /// A pipe only separates cells when it is neither escaped (`\|`) nor
    /// inside an inline code span, so `\|` and `a|b` stay in the cell.
    /// The outer pipes are optional, exactly as in GitHub's grammar.
    static func splitCells(_ line: String) -> [String] {
        let characters = Array(line)
        var cells: [String] = []
        var current = ""
        var escaped = false
        var inCode = false
        var codeRun = 0
        var endsWithSeparator = false
        var index = 0

        while index < characters.count {
            let character = characters[index]

            if escaped {
                if inCode {
                    // A code span keeps its backslashes.
                    current.append("\\")
                    current.append(character)
                } else if character == "|" || character == "\\" {
                    current.append(character)
                } else {
                    current.append("\\")
                    current.append(character)
                }
                escaped = false
                endsWithSeparator = false
                index += 1
                continue
            }

            if character == "\\" {
                escaped = true
                endsWithSeparator = false
                index += 1
                continue
            }

            if character == "`" {
                var run = 0
                var scan = index
                while scan < characters.count, characters[scan] == "`" {
                    run += 1
                    scan += 1
                }
                if !inCode {
                    inCode = true
                    codeRun = run
                } else if run == codeRun {
                    inCode = false
                    codeRun = 0
                }
                current.append(String(repeating: "`", count: run))
                endsWithSeparator = false
                index = scan
                continue
            }

            if character == "|", !inCode {
                cells.append(current)
                current = ""
                endsWithSeparator = true
                index += 1
                continue
            }

            current.append(character)
            endsWithSeparator = false
            index += 1
        }

        if escaped { current.append("\\") }
        cells.append(current)

        let trimmedLine = line.trimmingCharacters(in: .whitespaces)
        if trimmedLine.hasPrefix("|"), !cells.isEmpty {
            cells.removeFirst()
        }
        if endsWithSeparator, !cells.isEmpty {
            cells.removeLast()
        }
        if cells.isEmpty {
            cells = [""]
        }

        return cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Pad a short row with empty cells and cut a long one, so every row has
    /// the column count the delimiter row asked for.
    static func normalise(_ cells: [String], to count: Int) -> [String] {
        if cells.count < count {
            return cells + Array(repeating: "", count: count - cells.count)
        }
        if cells.count > count {
            return Array(cells.prefix(count))
        }
        return cells
    }
}

// MARK: - Inline text

/// Inline Markdown → `AttributedString`.
enum MarkdownInline {
    static func attributed(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .full,
                failurePolicy: .returnPartiallyParsedIfPossible
            )
        )) ?? AttributedString(text)
    }
}

// MARK: - Table view

/// A GFM pipe table.
///
/// The desktop renders one through the streamdown table components: a rounded,
/// hairline-bordered box that scrolls sideways, a muted header row and
/// hairline separators between the rows. This is the same grammar at phone
/// size — the table keeps the desktop's 18rem floor, so a narrow screen
/// scrolls sideways instead of crushing the columns.
struct MarkdownTable: View {
    let table: MarkdownTableModel

    /// The desktop's `min-w-[18rem]` — the table never shrinks below it.
    private static let minimumWidth: CGFloat = 288
    /// The widest a single cell grows before its text wraps.
    private static let maximumCellWidth: CGFloat = 220
    /// `px-2.5`
    private static let horizontalPadding: CGFloat = 10
    /// `py-1.5`
    private static let verticalPadding: CGFloat = 6

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            grid
                .frame(minWidth: Self.minimumWidth, maxWidth: .infinity, alignment: .leading)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
        // The desktop's `my-2`.
        .padding(.vertical, Metrics.space2)
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow(alignment: .center) {
                ForEach(Array(table.header.indices), id: \.self) { index in
                    headerCell(table.header[index], alignment: alignment(at: index))
                }
            }
            ForEach(Array(table.rows.indices), id: \.self) { rowIndex in
                GridRow {
                    ForEach(Array(table.rows[rowIndex].indices), id: \.self) { index in
                        bodyCell(
                            table.rows[rowIndex][index],
                            alignment: alignment(at: index),
                            isLastRow: rowIndex == table.rows.count - 1
                        )
                    }
                }
            }
        }
    }

    private func headerCell(_ text: String, alignment: MarkdownTableAlignment) -> some View {
        Text(MarkdownInline.attributed(text))
            .font(Typo.caption)
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: minimumTextWidth, maxWidth: Self.maximumCellWidth, alignment: frameAlignment(alignment))
            .frame(maxWidth: .infinity, alignment: frameAlignment(alignment))
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            .background(Palette.fill8)
            .overlay(alignment: .bottom) {
                rowSeparator
            }
    }

    private func bodyCell(_ text: String, alignment: MarkdownTableAlignment, isLastRow: Bool) -> some View {
        Text(MarkdownInline.attributed(text))
            .font(Typo.meta)
            .foregroundStyle(Palette.textPrimary)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: minimumTextWidth, maxWidth: Self.maximumCellWidth, alignment: frameAlignment(alignment))
            .frame(maxWidth: .infinity, alignment: frameAlignment(alignment))
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.vertical, Self.verticalPadding)
            .overlay(alignment: .bottom) {
                if !isLastRow {
                    rowSeparator
                }
            }
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(height: Metrics.hairline)
    }

    private func alignment(at index: Int) -> MarkdownTableAlignment {
        guard index < table.alignments.count else { return .left }
        return table.alignments[index]
    }

    private func frameAlignment(_ alignment: MarkdownTableAlignment) -> Alignment {
        switch alignment {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    /// The width a column's text never drops below.
    ///
    /// The columns share the table's 18rem floor, so a short table still fills
    /// the same space the desktop gives it.
    private var minimumTextWidth: CGFloat {
        let count = max(1, table.alignments.count)
        let shared = (Self.minimumWidth - Self.horizontalPadding * 2 * CGFloat(count)) / CGFloat(count)
        return max(48, shared)
    }
}
