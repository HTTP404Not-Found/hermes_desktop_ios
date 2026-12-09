import SwiftUI

/// The numbers the desktop shows about a subagent run.
///
/// The formats come from the desktop's own helpers
/// (apps/desktop/src/app/agents/index.tsx: fmtDuration, fmtTokens, fmtAge)
/// and apps/shared/src/format.ts (compactNumber).
enum SubagentFormat {

    /// How long the run has been going: "12.3 秒" below a minute, then
    /// "5 分 3 秒".
    static func duration(_ seconds: Double) -> String? {
        guard seconds > 0 else { return nil }
        if seconds < 60 {
            return String(format: "%.1f 秒", seconds)
        }
        let minutes = Int(seconds / 60)
        let rest = Int((seconds.truncatingRemainder(dividingBy: 60)).rounded())
        return "\(minutes) 分 \(rest) 秒"
    }

    /// The token count, shortened the way the desktop shortens it.
    static func compact(_ value: Double) -> String {
        let number = value
        guard number > 0 else { return "0" }
        func scaled(_ scaled: Double, _ suffix: String) -> String {
            var text = String(format: "%.1f", scaled)
            if text.hasSuffix(".0") { text.removeLast(2) }
            return text + suffix
        }
        if number >= 999_950 { return scaled(number / 1_000_000, "M") }
        if number >= 999.5 { return scaled(number / 1_000, "k") }
        return "\(Int(number.rounded()))"
    }

    /// How long ago the run last moved: "剛才", then seconds, minutes, hours.
    static func age(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int((now.timeIntervalSince(date)).rounded()))
        if seconds < 2 { return "剛才" }
        if seconds < 60 { return "\(seconds) 秒前" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) 分鐘前" }
        return "\(Int(seconds / 3600)) 小時前"
    }
}

/// What a run tells about itself under its task.
///
/// The desktop's SubagentRow
/// (apps/desktop/src/app/agents/index.tsx:342) puts three things under the
/// goal: the facts line, the run's own activity lines, and the files it
/// wrote and read.
struct SubagentRunFacts: View {
    var item: HermesSubagent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            facts
            stream
            files
        }
    }

    // MARK: - Pieces

    /// Model, how long it has been running, how many tools it used, how many
    /// tokens it spent and when it last moved.
    private var facts: some View {
        let parts = factsParts
        return Group {
            if !parts.isEmpty {
                Text(parts.joined(separator: " · "))
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var factsParts: [String] {
        var parts: [String] = []
        if let model = item.model, !model.isEmpty {
            parts.append(model)
        }
        if let duration = SubagentFormat.duration(item.durationSeconds ?? Double(item.elapsedSeconds(at: Date()))) {
            parts.append(duration)
        }
        if let tools = item.toolCount, tools > 0 {
            parts.append("\(tools) 個工具")
        }
        let tokens = (item.inputTokens ?? 0) + (item.outputTokens ?? 0)
        if tokens > 0 {
            parts.append("\(SubagentFormat.compact(Double(tokens))) 詞元")
        }
        parts.append("更新於 \(SubagentFormat.age(item.updatedAt))")
        return parts
    }

    /// The run's own activity, the last ten lines.
    ///
    /// This is the desktop's `SubagentRow` (apps/desktop/src/app/agents/index.tsx:342),
    /// which shows the last two lines while it is folded and the last ten
    /// while it is open. The detail is the open state, so it shows ten.
    private var stream: some View {
        let entries = Array(item.stream.suffix(10))
        return Group {
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(entries) { entry in
                        Text(entry.text)
                            .font(entry.kind == .tool ? Typo.monoSmall : Typo.micro)
                            .foregroundStyle(entry.isError ? Palette.badgeRed : Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 8)
            }
        }
    }

    /// The files the run wrote and read: "+ path" for the ones it wrote,
    /// "· path" for the ones it read, the first eight.
    private var files: some View {
        let lines = item.filesWritten.map { "+ \($0)" } + item.filesRead.map { "· \($0)" }
        return Group {
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("檔案")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                    ForEach(Array(lines.prefix(8)), id: \.self) { line in
                        Text(line)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if lines.count > 8 {
                        Text("還有 \(lines.count - 8) 個檔案")
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                .padding(.leading, 8)
            }
        }
    }
}
