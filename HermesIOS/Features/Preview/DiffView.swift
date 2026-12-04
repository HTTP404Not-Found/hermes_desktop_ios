import SwiftUI

/// A line diff, computed with a longest-common-subsequence pass so the
/// review view on the phone reads like the desktop's.
struct DiffView: View {
    var oldText: String
    var newText: String

    private var rows: [DiffRow] {
        DiffEngine.rows(oldText: oldText, newText: newText)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 0) {
                        Text(row.oldNumber.map(String.init) ?? "")
                            .frame(width: 34, alignment: .trailing)
                            .foregroundStyle(Palette.textQuaternary)
                        Text(row.newNumber.map(String.init) ?? "")
                            .frame(width: 34, alignment: .trailing)
                            .foregroundStyle(Palette.textQuaternary)
                        Text(row.text.isEmpty ? " " : row.text)
                            .padding(.leading, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(Typo.monoSmall)
                    .foregroundStyle(row.kind == .removed ? Palette.badgeRed : Palette.textPrimary)
                    .background(row.kind == .removed ? Palette.badgeRed.opacity(0.08) : Color.clear)
                    .padding(.vertical, 1)
                }
            }
            .padding(.vertical, 8)
        }
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.sunken)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }
}

enum DiffKind { case context, added, removed }

struct DiffRow: Identifiable {
    let id = UUID()
    var kind: DiffKind
    var text: String
    var oldNumber: Int?
    var newNumber: Int?
}

enum DiffEngine {
    static func rows(oldText: String, newText: String) -> [DiffRow] {
        let oldLines = oldText.components(separatedBy: .newlines)
        let newLines = newText.components(separatedBy: .newlines)

        let table = lcsTable(oldLines, newLines)
        var result: [DiffRow] = []
        var i = 0
        var j = 0
        var oldNumber = 1
        var newNumber = 1

        while i < oldLines.count || j < newLines.count {
            if i < oldLines.count && j < newLines.count && oldLines[i] == newLines[j] {
                result.append(DiffRow(kind: .context, text: oldLines[i], oldNumber: oldNumber, newNumber: newNumber))
                oldNumber += 1
                newNumber += 1
                i += 1
                j += 1
            } else if j < newLines.count, i < oldLines.count, table[i][j + 1] >= table[i + 1][j] {
                result.append(DiffRow(kind: .removed, text: oldLines[i], oldNumber: oldNumber, newNumber: nil))
                oldNumber += 1
                i += 1
            } else if j < newLines.count {
                result.append(DiffRow(kind: .added, text: newLines[j], oldNumber: nil, newNumber: newNumber))
                newNumber += 1
                j += 1
            } else {
                result.append(DiffRow(kind: .removed, text: oldLines[i], oldNumber: oldNumber, newNumber: nil))
                oldNumber += 1
                i += 1
            }
        }
        return result
    }

    private static func lcsTable(_ a: [String], _ b: [String]) -> [[Int]] {
        var table = Array(
            repeating: Array(repeating: 0, count: b.count + 1),
            count: a.count + 1
        )
        guard !a.isEmpty, !b.isEmpty else { return table }
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j]
                    ? table[i + 1][j + 1] + 1
                    : max(table[i + 1][j], table[i][j + 1])
            }
        }
        return table
    }
}
