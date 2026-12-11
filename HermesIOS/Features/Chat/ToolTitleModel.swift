import Foundation

// MARK: - B3 semantic tool rows

/// The states a tool row renders in. Mirrors the desktop's ToolStatus
/// (tool/fallback-model/types.ts:4: error/notice/running/success/warning)
/// plus the pending title state the desktop derives from the part state.
enum ToolRowStatus: Equatable {
    case pending, running, success, notice, warning, error
}

/// One known tool's icon and semantic titles. The titles are the desktop's
/// official traditional strings: assistant.tool.titles.<name>.done/pending
/// from i18n/zh-hant_assistant.ts (the zh-hant locale); the icons are the
/// desktop's TOOL_META (fallback-model/index.ts:148) mapped to SF Symbols.
struct ToolTitleSpec: Hashable {
    let symbol: String
    let done: String
    let pending: String
}

/// B3: the semantic title, subtitle and status a tool row shows instead of
/// the raw tool name. Mirrors fallback-model/index.ts (TOOL_META, toolMeta,
/// titleForTool, toolStatus) and the subtitle targets that module builds.
enum ToolTitleModel {
    static let specs: [String: ToolTitleSpec] = [
        "browser_click": .init(symbol: "globe", done: "已點擊頁面元素", pending: "正在點擊頁面元素"),
        "browser_fill": .init(symbol: "globe", done: "已填寫表單欄位", pending: "正在填寫表單欄位"),
        "browser_navigate": .init(symbol: "globe", done: "已開啟頁面", pending: "正在開啟頁面"),
        "browser_snapshot": .init(symbol: "globe", done: "已擷取頁面快照", pending: "正在擷取頁面快照"),
        "browser_take_screenshot": .init(symbol: "photo", done: "已擷取截圖", pending: "正在擷取截圖"),
        "browser_type": .init(symbol: "globe", done: "已在頁面輸入", pending: "正在頁面輸入"),
        "clarify": .init(symbol: "questionmark.circle", done: "已提問", pending: "正在提問"),
        "cronjob": .init(symbol: "clock", done: "Cron 工作", pending: "正在安排 Cron 工作"),
        "edit_file": .init(symbol: "pencil", done: "已編輯檔案", pending: "正在編輯檔案"),
        "execute_code": .init(symbol: "terminal", done: "已執行程式碼", pending: "正在撰寫腳本"),
        "image_generate": .init(symbol: "photo", done: "已生成圖片", pending: "正在生成圖片"),
        "list_files": .init(symbol: "folder", done: "已列出檔案", pending: "正在列出檔案"),
        "memory": .init(symbol: "brain.head.profile", done: "已儲存至記憶", pending: "正在儲存至記憶"),
        "patch": .init(symbol: "pencil", done: "已修補檔案", pending: "正在修補檔案"),
        "read_file": .init(symbol: "doc", done: "已讀取檔案", pending: "正在讀取檔案"),
        "search_files": .init(symbol: "magnifyingglass", done: "已搜尋檔案", pending: "正在搜尋檔案"),
        "session_search_recall": .init(symbol: "magnifyingglass", done: "已搜尋工作階段歷史", pending: "正在搜尋工作階段歷史"),
        "terminal": .init(symbol: "terminal", done: "已執行指令", pending: "正在執行指令"),
        "todo": .init(symbol: "wrench.and.screwdriver", done: "已更新待辦", pending: "正在更新待辦"),
        "vision_analyze": .init(symbol: "eye", done: "已分析圖片", pending: "正在分析圖片"),
        "web_extract": .init(symbol: "globe", done: "已讀取網頁", pending: "正在讀取網頁"),
        "web_search": .init(symbol: "magnifyingglass", done: "已搜尋網頁", pending: "正在搜尋網頁"),
        "write_file": .init(symbol: "pencil", done: "已編輯檔案", pending: "正在編輯檔案")
    ]

    static func symbol(for name: String) -> String {
        if let spec = specs[name] { return spec.symbol }
        // PREFIX_META: browser_/web_ prefixed unknown tools keep the globe.
        if name.hasPrefix("browser_") { return "globe" }
        if name.hasPrefix("web_") { return "globe" }
        return "wrench.and.screwdriver"
    }

    static func title(for name: String, running: Bool) -> String {
        if let spec = specs[name] { return running ? spec.pending : spec.done }
        // titleForTool: strip the browser_/web_ prefix, split on underscores,
        // capitalize each word, join with spaces.
        let stripped: String
        if name.hasPrefix("browser_") {
            stripped = String(name.dropFirst("browser_".count))
        } else if name.hasPrefix("web_") {
            stripped = String(name.dropFirst("web_".count))
        } else {
            stripped = name
        }
        let words = stripped.split(separator: "_").map { word -> String in
            guard let first = word.first else { return String(word) }
            return String(first).uppercased() + String(word.dropFirst())
        }.joined(separator: " ")
        let action = words.isEmpty ? name : words
        if running {
            // titleTemplates.runningPrefixedTool / runningTool.
            if name.hasPrefix("browser_") { return "正在執行瀏覽器" + action }
            if name.hasPrefix("web_") { return "正在執行網頁" + action }
            return "正在執行 " + action
        }
        // titleTemplates.prefixedDone: prefix and action stay connected.
        if name.hasPrefix("browser_") { return "瀏覽器" + action }
        if name.hasPrefix("web_") { return "網頁" + action }
        return action
    }

    /// The row's status, mirroring toolStatus: with a result, the result
    /// decides; without one, the call's own state does.
    static func status(call: HermesToolCall, output: HermesToolResult?) -> ToolRowStatus {
        guard let result = output else {
            switch call.state {
            case .succeeded: return .success
            case .failed: return .warning
            case .pending: return .pending
            case .running: return .running
            }
        }
        let failed = result.isError || ToolOutput.isError(result.output)
        guard failed else { return .success }
        // The desktop's heuristics: a read_file miss is a notice, a memory
        // failure warns. The terminal "exit code 1 only" notice needs the
        // exit-code result shape and stays a plain error here.
        if call.name == "read_file", result.output.contains("File not found") { return .notice }
        if call.name == "memory" { return .warning }
        return .error
    }

    /// The subtitle: what the tool acted on — the file, the command, the
    /// query. Mirrors the targets buildToolView derives (fileEditPath,
    /// readFileDisplayTarget, shellCommand).
    static func subtitle(call: HermesToolCall, output: HermesToolResult?) -> String? {
        let args = call.arguments ?? [:]
        func argString(_ keys: [String]) -> String? {
            for key in keys {
                if let text = args[key]?.string, !text.isEmpty { return text }
            }
            return nil
        }
        switch call.name {
        case "read_file":
            // readFileDisplayTarget: an inherited preview wins; else the
            // file's basename plus a line-range label.
            if let preview = argString(["preview"]) { return preview }
            guard let path = argString(["path", "file", "filepath"]) else { return nil }
            let base = basename(path)
            let label = lineLabel(args)
            return [base, label].filter { !$0.isEmpty }.joined(separator: " ")
        case "terminal", "execute_code":
            // shellCommand: the real command; the row shows its first line.
            guard let command = argString(["command", "code", "preview"]) else { return nil }
            return ToolOutput.firstLine(command)
        case "edit_file", "write_file", "patch":
            guard let path = argString(["path", "file", "filepath"]) else { return nil }
            return basename(path)
        case "web_search":
            return argString(["query"])
        case "web_extract":
            return argString(["url"])
        case "search_files":
            return argString(["query", "pattern"])
        case "list_files":
            return argString(["path"])
        default:
            return nil
        }
    }

    private static func basename(_ path: String) -> String {
        // fileEditBasename: normalize separators, keep the last component.
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespaces)
        let parts = normalized.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        return parts.last ?? normalized
    }

    private static func lineLabel(_ args: [String: HermesValue]) -> String {
        // readFileLineLabel: only when the call asked for a line range.
        guard let offset = args["offset"]?.number, offset > 0 else { return "" }
        if let limit = args["limit"]?.number, limit > 1 {
            return "L" + String(Int(offset)) + "-" + String(Int(offset) + Int(limit) - 1)
        }
        return "L" + String(Int(offset))
    }
}
