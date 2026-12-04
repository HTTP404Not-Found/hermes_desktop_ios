import SwiftUI

// MARK: - Entry

/// One entry in the "/" palette.
struct SlashCommandEntry: Identifiable, Hashable {
    /// The three groups the desktop's palette is divided into.
    enum Kind: String, CaseIterable, Hashable {
        case command = "指令"
        case skill = "技能"
        case option = "選項"

        var symbol: String {
            switch self {
            case .command: return "terminal.fill"
            case .skill: return "sparkles"
            case .option: return "slider.horizontal.3"
            }
        }
    }

    var id: String
    /// The text shown in the row — for a command the bare name, for an option
    /// the complete token.
    var name: String
    var description: String
    var kind: Kind
    /// The text inserted into the composer when the row is picked.
    var token: String

    var isSkill: Bool { kind == .skill }
}

// MARK: - Catalog

/// The offline command table.
///
/// The desktop asks the gateway for `commands.catalog`; that RPC is not
/// implemented on the iOS side yet, so the table lives here — in one place —
/// and can be swapped for a fetched list by handing `entries:` to the palette.
enum SlashCommandCatalog {

    static let catalog: [SlashCommandEntry] = commands + skills + options

    // MARK: 指令

    static let commands: [SlashCommandEntry] = [
        entry("/help", "顯示所有可用的指令"),
        entry("/clear", "清空這個對話的畫面"),
        entry("/compact", "壓縮目前的對話脈絡，只留重點"),
        entry("/resume", "從最近的對話繼續"),
        entry("/sessions", "開啟對話選擇器"),
        entry("/model", "切換這個對話使用的模型"),
        entry("/personality", "切換助理的人格"),
        entry("/skin", "切換介面主題"),
        entry("/status", "查看連線與工作階段狀態"),
        entry("/cost", "查看目前的用量與花費"),
        entry("/memory", "查看或編輯長期記憶"),
        entry("/plan", "先產出實作計畫，再開始動工"),
        entry("/review", "檢查工作區目前的變更"),
        entry("/commit", "提交工作區目前的變更"),
        entry("/undo", "復原上一次變更"),
        entry("/export", "匯出目前的對話"),
    ]

    // MARK: 技能

    static let skills: [SlashCommandEntry] = [
        skill("/code-review", "逐檔檢查程式碼變更並指出問題"),
        skill("/test-writer", "為現有程式碼補上測試"),
        skill("/refactor", "重構程式碼並保持行為不變"),
        skill("/debug", "追查錯誤的根本原因"),
        skill("/doc-writer", "為模組撰寫說明文件"),
        skill("/security-audit", "檢查程式碼的安全風險"),
        skill("/perf", "找出效能熱點並提出改善"),
        skill("/migrate", "執行資料庫或設定的遷移"),
    ]

    // MARK: 選項

    static let options: [SlashCommandEntry] = [
        option("/effort low", "把思考深度設為最低"),
        option("/effort medium", "把思考深度設為中等"),
        option("/effort high", "把思考深度設為最高"),
        option("/approval manual", "每個工具動作都要手動核准"),
        option("/approval smart", "由 Hermes 判斷是否需要核准"),
        option("/approval off", "關閉工具核准"),
        option("/cwd .", "以目前的工作目錄繼續"),
    ]

    // MARK: Builders

    private static func entry(_ name: String, _ description: String) -> SlashCommandEntry {
        SlashCommandEntry(
            id: "cmd:\(name)",
            name: name,
            description: description,
            kind: .command,
            token: name
        )
    }

    private static func skill(_ name: String, _ description: String) -> SlashCommandEntry {
        SlashCommandEntry(
            id: "skill:\(name)",
            name: name,
            description: description,
            kind: .skill,
            token: name
        )
    }

    private static func option(_ token: String, _ description: String) -> SlashCommandEntry {
        SlashCommandEntry(
            id: "opt:\(token)",
            name: token,
            description: description,
            kind: .option,
            token: token
        )
    }
}

// MARK: - Palette

/// The "/" completion palette.
///
/// Grouped under 指令 / 技能 / 選項, the way the desktop groups them. Picking a
/// command inserts it as a chip in the composer; picking an option inserts the
/// whole token; the trailing play button runs a command straight away.
struct SlashCommandPalette: View {
    var accent: Color = Primitive.blue
    var entries: [SlashCommandEntry]?
    var isLoading: Bool = false
    var onInsertChip: (SlashCommandEntry) -> Void = { _ in }
    var onInsertToken: (String) -> Void = { _ in }
    var onRun: (SlashCommandEntry) -> Void = { _ in }

    @State private var query = ""

    private var source: [SlashCommandEntry] {
        entries ?? SlashCommandCatalog.catalog
    }

    private var filtered: [SlashCommandEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return source }
        return source.filter { entry in
            entry.name.localizedCaseInsensitiveContains(trimmed)
                || entry.description.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private var grouped: [(kind: SlashCommandEntry.Kind, entries: [SlashCommandEntry])] {
        SlashCommandEntry.Kind.allCases.compactMap { kind in
            let items = filtered.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind, items)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField

            if isLoading {
                loadingState
            } else if filtered.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(grouped, id: \.kind) { section in
                            groupSection(section.kind, entries: section.entries)
                        }
                    }
                    .padding(.horizontal, ChatSurfaceLayout.gutter)
                    .padding(.vertical, Metrics.space4)
                }
            }
        }
        .background(Palette.canvas)
    }

    // MARK: Pieces

    private var searchField: some View {
        SearchField(text: $query, placeholder: "搜尋指令")
            .padding(.horizontal, ChatSurfaceLayout.gutter)
            .padding(.vertical, Metrics.space3)
    }

    private func groupSection(
        _ kind: SlashCommandEntry.Kind,
        entries: [SlashCommandEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(kind.rawValue)
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    row(entry)
                    if entry.id != entries.last?.id {
                        Divider().overlay(Palette.separator)
                    }
                }
            }
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(Palette.elevated)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
            }
        }
    }

    private func row(_ entry: SlashCommandEntry) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: entry.kind.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(entry.isSkill ? accent : Palette.textTertiary)
                .frame(width: 22, height: 22)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                        .fill(entry.isSkill ? accent.opacity(0.14) : Palette.fill8)
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(Typo.monoTitle)
                        .foregroundStyle(Palette.textPrimary)
                    if entry.isSkill {
                        TagPill(text: "技能", systemImage: "sparkles", tint: accent)
                    }
                }
                Text(entry.description)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            if entry.kind != .option {
                Button {
                    onRun(entry)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 30, height: 30)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Palette.fill8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("直接執行 \(entry.name)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.kind == .option {
                onInsertToken(entry.token)
            } else {
                onInsertChip(entry)
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(entry.name)
        .accessibilityHint(entry.kind == .option ? "插入指令" : "加入輸入列")
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            Text("正在載入指令…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "magnifyingglass",
            title: "找不到符合的指令",
            message: "換個關鍵字試試，或直接輸入完整的指令名稱。"
        )
    }
}
