import Foundation
import SwiftUI

// MARK: - B4 tool run grouping

/// Mirrors the desktop's splitRunItems (tool/fallback.tsx:1064): a range of
/// consecutive tool calls splits into cards that render in place and runs of
/// ephemeral activity that collapse into one summary line. Order is preserved:
/// a turn that reads, edits, then reads again shows a summary, the card, then
/// a second summary, in the sequence it happened.
enum ToolRunItem: Equatable {
    case card(index: Int)
    case run(start: Int, end: Int)
}

enum ToolRunGrouping {
    /// tool-render-class.ts: file edits are the deliverable of the turn, and
    /// clarify / image_generate / delegate_task / the consent cards draw their
    /// own surfaces — none of them fold into a run's summary.
    static let cardTools: Set<String> = [
        "clarify", "delegate_task", "image_generate", "manage_catalog",
        "manage_connections", "set_theme", "setup_beat",
        "edit_file", "patch", "write_file"
    ]

    static func isCardTool(_ name: String) -> Bool {
        cardTools.contains(name)
    }

    static func split(names: [String]) -> [ToolRunItem] {
        var items: [ToolRunItem] = []
        var runOpen = false
        for (index, name) in names.enumerated() {
            if name.isEmpty || isCardTool(name) {
                runOpen = false
                items.append(.card(index: index))
                continue
            }
            if runOpen {
                if case let .run(start, _) = items[items.count - 1] {
                    items[items.count - 1] = .run(start: start, end: index)
                }
            } else {
                runOpen = true
                items.append(.run(start: index, end: index))
            }
        }
        return items
    }
}

// MARK: - Run summary

/// The one grey line that stands in for a run — the mirror of the desktop's
/// summarizeToolRun (tool/run-summary.ts). Its category copy is English
/// literals there; the iOS copy requirement makes these traditional. The
/// clause order is fixed so the same run always reads the same way.
enum ToolRunSummary {
    enum Category {
        case edit, explore, search, read, browse, interact, analyze, run, delegate, other
    }

    /// Fixed clause order (run-summary.ts CATEGORY_ORDER).
    static let categoryOrder: [Category] = [
        .edit, .explore, .search, .read, .browse, .interact, .analyze, .run, .delegate, .other
    ]

    struct Copy {
        let noun: String
        let past: String
        let present: String
    }

    static let copy: [Category: Copy] = [
        .analyze: Copy(noun: "圖片", past: "已分析", present: "正在分析"),
        .browse: Copy(noun: "頁面", past: "已開啟", present: "正在開啟"),
        .delegate: Copy(noun: "任務", past: "已委派", present: "正在委派"),
        .edit: Copy(noun: "檔案", past: "已編輯", present: "正在編輯"),
        .explore: Copy(noun: "檔案", past: "已探索", present: "正在探索"),
        .interact: Copy(noun: "瀏覽器操作", past: "已執行", present: "正在執行"),
        .other: Copy(noun: "工具", past: "已使用", present: "正在使用"),
        .read: Copy(noun: "頁面", past: "已讀取", present: "正在讀取"),
        .run: Copy(noun: "指令", past: "已執行", present: "正在執行"),
        .search: Copy(noun: "查詢", past: "已搜尋", present: "正在搜尋")
    ]

    /// Routed by name so a web search never counts as an explored file;
    /// browser tools other than navigation are interaction, not page loads.
    static let toolCategory: [String: Category] = [
        "browser_navigate": .browse,
        "delegate_task": .delegate,
        "execute_code": .run,
        "list_files": .explore,
        "read_file": .explore,
        "search_files": .explore,
        "session_search_recall": .search,
        "terminal": .run,
        "vision_analyze": .analyze,
        "web_extract": .read,
        "web_search": .search
    ]

    static let fileEditTools: Set<String> = ["edit_file", "patch", "write_file"]

    static func category(of name: String) -> Category {
        if fileEditTools.contains(name) { return .edit }
        if let mapped = toolCategory[name] { return mapped }
        if name.hasPrefix("browser_") { return .interact }
        return .other
    }

    /// One call is one thing everywhere except web_extract, which takes a
    /// list of URLs.
    static func unitCount(_ call: HermesToolCall) -> Int {
        guard call.name == "web_extract" else { return 1 }
        if let urls = call.arguments?["urls"]?.array, !urls.isEmpty { return urls.count }
        return 1
    }

    static func isPending(_ call: HermesToolCall, results: [String: HermesToolResult]) -> Bool {
        results[call.id] == nil && call.finishedAt == nil
    }

    static func hasFailed(_ call: HermesToolCall, results: [String: HermesToolResult]) -> Bool {
        if let result = results[call.id] {
            return result.isError || ToolOutput.isError(result.output)
        }
        return call.state == .failed
    }

    static func summarize(calls: [HermesToolCall], results: [String: HermesToolResult], live: Bool) -> String {
        // While the run is live, the category of its most recent outstanding
        // call narrates in the present tense; sequential gaps fall back to the
        // most recent call, the one the live ticker would show anyway.
        let narrating: HermesToolCall?
        if live {
            narrating = calls.first(where: { isPending($0, results: results) }) ?? calls.last
        } else {
            narrating = nil
        }
        let liveCategory = narrating.flatMap { category(of: $0.name) }

        var groups: [Category: [HermesToolCall]] = [:]
        for call in calls {
            groups[category(of: call.name), default: []].append(call)
        }

        var clauses: [String] = []
        for category in categoryOrder {
            guard let group = groups[category], !group.isEmpty else { continue }
            clauses.append(clause(category: category, group: group, live: category == liveCategory))
        }

        let failedCount = calls.filter { hasFailed($0, results: results) }.count
        if failedCount > 0 {
            // zh-hant failedOne/failedMany (assistant.tool.*).
            clauses.append(failedCount == 1 ? "1 個步驟失敗" : String(failedCount) + " 個步驟失敗")
        }

        // The desktop joins clauses with a comma and lowercases every clause
        // but the first; Chinese has no case, and the enumeration comma is
        // the natural separator.
        return clauses.joined(separator: "、")
    }

    static func clause(category: Category, group: [HermesToolCall], live: Bool) -> String {
        let categoryCopy = copy[category] ?? Copy(noun: "工具", past: "已使用", present: "正在使用")
        let verb = live ? categoryCopy.present : categoryCopy.past
        let count = group.reduce(0) { $0 + unitCount($1) }
        let target = (count == 1 && category != .interact) ? toolTarget(group[0]) : ""
        if !target.isEmpty && (live || category != .run) {
            return verb + " " + target
        }
        return verb + " " + String(count) + " 個" + categoryCopy.noun
    }

    /// The thing a tool acted on, as the header should name it.
    static func toolTarget(_ call: HermesToolCall) -> String {
        let args = call.arguments ?? [:]
        func argString(_ keys: [String]) -> String? {
            for key in keys {
                if let text = args[key]?.string, !text.isEmpty { return text }
            }
            return nil
        }
        switch category(of: call.name) {
        case .run:
            // The desktop runs the command through summarizeShellCommand
            // (compound splitting, pipe-tail and redirect stripping); the row
            // here keeps the first line instead.
            guard let command = argString(["command", "code"]) else { return "" }
            return ToolOutput.firstLine(command) ?? ""
        case .search:
            guard let query = argString(["query", "search_term"]) else { return "" }
            return "「" + compactPreview(query, 48) + "」"
        case .read, .browse:
            return hostname(of: firstURL(in: args))
        case .edit, .explore, .other, .interact, .analyze, .delegate:
            if let path = argString(["path", "file", "filepath"]) {
                return ToolTitleModel.basename(path)
            }
            return argString(["query", "url"]) ?? ""
        }
    }

    static func compactPreview(_ text: String, _ max: Int) -> String {
        text.count <= max ? text : String(text.prefix(max)) + "…"
    }

    /// The first http(s) URL among the argument strings; the desktop's
    /// findFirstUrl walks nested shapes, this reads the common keys plus a
    /// flat scan.
    static func firstURL(in args: [String: HermesValue]) -> String {
        if let url = args["url"]?.string, url.hasPrefix("http") { return url }
        if let urls = args["urls"]?.array {
            for value in urls {
                if let text = value.string, text.hasPrefix("http") { return text }
            }
        }
        for value in args.values {
            if let text = value.string, text.hasPrefix("http://") || text.hasPrefix("https://") { return text }
        }
        return ""
    }

    static func hostname(of urlText: String) -> String {
        guard !urlText.isEmpty, let url = URL(string: urlText), let host = url.host else { return "" }
        return host
    }
}

// MARK: - The grouped feed

/// The tool feed of one turn: cards render in place, stretches of activity
/// collapse into a summary line that expands to the rows underneath (B4).
struct ToolCallFeed: View {
    var turn: HermesTurn
    var accent: Color = Primitive.blue

    @Environment(HermesStore.self) private var store

    private var visibleCalls: [HermesToolCall] {
        turn.toolCalls.filter { !store.dismissedToolRows.contains($0.id) }
    }

    var body: some View {
        let calls = visibleCalls
        let items = ToolRunGrouping.split(names: calls.map(\.name))
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .card(let index):
                    row(calls[index])
                case .run(let start, let end) where start == end:
                    row(calls[start])
                case .run(let start, let end):
                    ToolRunGroupView(
                        calls: Array(calls[start...end]),
                        results: turn.toolResults,
                        live: turn.isStreaming && end == calls.count - 1,
                        accent: accent
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ call: HermesToolCall) -> some View {
        if let info = AgentDelivery.info(call: call, result: turn.toolResults[call.id]) {
            // A delivery command leaves a receipt, not a terminal row (the
            // desktop's AgentDeliveryNotice).
            AgentDeliveryNotice(info: info)
        } else {
            ToolCallCard(call: call, accent: accent, output: turn.toolResults[call.id])
            if let result = turn.toolResults[call.id] {
                ToolResultView(result: result)
            }
        }
    }
}

/// A run of two or more activity calls: the summary line stands in for them
/// until it is opened (the desktop's ToolRunHeader/ToolRunFrame).
struct ToolRunGroupView: View {
    var calls: [HermesToolCall]
    var results: [String: HermesToolResult]
    var live: Bool
    var accent: Color = Primitive.blue

    @State private var expanded = false

    private var summaryText: String {
        ToolRunSummary.summarize(calls: calls, results: results, live: live)
    }

    /// startedAt minimum to finishedAt maximum (or now while live), Ns / M:SS.
    private var durationText: String? {
        guard let start = calls.compactMap(\.startedAt).min() else { return nil }
        let end = live ? Date() : calls.compactMap(\.finishedAt).max()
        guard let end, end > start else { return nil }
        let whole = Int(end.timeIntervalSince(start))
        if whole < 60 {
            return String(whole) + "s"
        }
        return String(whole / 60) + ":" + String(format: "%02d", whole % 60)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    if live {
                        PulseBars(tint: accent)
                            .frame(width: 18)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.badgeGreen)
                            .frame(width: 18)
                    }

                    Text(summaryText)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)

                    Text(String(calls.count) + " 個步驟")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)

                    if let durationText {
                        Text(durationText)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                    }

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                ForEach(calls) { call in
                    if let info = AgentDelivery.info(call: call, result: results[call.id]) {
                        AgentDeliveryNotice(info: info)
                    } else {
                        ToolCallCard(call: call, accent: accent, output: results[call.id])
                        if let result = results[call.id] {
                            ToolResultView(result: result)
                        }
                    }
                }
            }
        }
    }
}
