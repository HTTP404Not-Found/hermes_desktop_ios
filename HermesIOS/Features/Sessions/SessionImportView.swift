import Foundation
import Observation
import SwiftUI

// MARK: - Gateway payloads
//
// The desktop reaches the source machine's Claude Code and Codex transcripts
// through three JSON-RPC methods on the gateway. These are the shapes they
// answer with.

struct ForeignPagePayload: Decodable {
    struct Row: Decodable {
        var id: String
        var source: String
        var label: String?
        var title: String?
        var cwd: String?
        var mtime: Double?
        var turnCount: Int?
        var excerpt: String?
    }

    var sessions: [Row]?
    var nextOffset: Int?
    var host: String?
    var unreadable: Int?
}

struct ForeignPreviewPayload: Decodable {
    struct Message: Decodable {
        var role: String?
        var content: String?
    }

    var truncated: Bool?
    var messages: [Message]?
    var total: Int?
    var alreadyImported: String?
    var cwd: String?
}

// MARK: - Local model

/// One conversation that lives on the source machine and can be copied into
/// Hermes.
struct ForeignConversation: Identifiable, Hashable {

    enum Source: String, Hashable {
        case claudeCode = "claude"
        case codex = "codex"
        case other = "other"

        var label: String {
            switch self {
            case .claudeCode: return "Claude Code"
            case .codex: return "Codex"
            case .other: return "其他來源"
            }
        }

        init(wireValue: String) {
            switch wireValue.lowercased() {
            case "claude", "claude-code", "claudecode": self = .claudeCode
            case "codex": self = .codex
            default: self = .other
            }
        }
    }

    let id: String
    let source: Source
    let title: String
    let workingDirectory: String?
    let excerpt: String?
    let turnCount: Int
    let modifiedAt: Date?

    var previewMarkdown: String {
        var lines: [String] = []
        lines.append("### \(title)")
        if let workingDirectory, !workingDirectory.isEmpty {
            lines.append("`\(workingDirectory)`")
        }
        lines.append("")
        lines.append(excerpt ?? "這場對話沒有可預覽的內容。")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Store

/// The import screen's own state.
///
/// The foreign-session API is served by the gateway, not by the phone, so this
/// store talks to the gateway over the same socket the turns travel on. A
/// gateway that does not know the method answers with an error, and the screen
/// says so rather than inventing a list.
@MainActor
@Observable
final class SessionImportStore {

    enum SourceFilter: String, CaseIterable, Identifiable {
        case all
        case claudeCode
        case codex

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .claudeCode: return "Claude Code"
            case .codex: return "Codex"
            }
        }
    }

    var sourceFilter: SourceFilter = .all
    var query = ""

    private(set) var conversations: [ForeignConversation] = []
    private(set) var previews: [String: [ForeignPreviewPayload.Message]] = [:]
    private(set) var alreadyImported: [String: String] = [:]
    private(set) var isLoading = false
    private(set) var isPreviewLoading = false
    private(set) var importingID: String?
    private(set) var nextOffset: Int?
    private(set) var statusMessage: String?

    @ObservationIgnored private let socket = HermesGatewaySocket()
    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await socket.configure(baseURL: settings.normalizedServerURL, token: settings.apiKey)
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    // MARK: Loading

    func load() async {
        await loadPage(offset: 0, replacing: true)
    }

    func loadMore() async {
        guard let offset = nextOffset else { return }
        await loadPage(offset: offset, replacing: false)
    }

    private func loadPage(offset: Int, replacing: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let value = try await call(
                "session.foreign.list",
                params: ["offset": .number(Double(offset)), "limit": .number(60)]
            )
            let page = try Self.decodePage(value)
            let rows = (page.sessions ?? []).map(Self.conversation(from:))
            conversations = replacing ? rows : conversations + rows
            nextOffset = page.nextOffset
            if let unreadable = page.unreadable, unreadable > 0 {
                statusMessage = "有 \(unreadable) 個對話無法讀取，已略過。"
            } else {
                statusMessage = nil
            }
        } catch {
            if replacing { conversations = [] }
            nextOffset = nil
            statusMessage = HermesStore.describe(error)
        }
    }

    // MARK: Preview & import

    func loadPreview(for conversation: ForeignConversation) async {
        guard previews[conversation.id] == nil else { return }
        isPreviewLoading = true
        defer { isPreviewLoading = false }
        do {
            let value = try await call(
                "session.foreign.preview",
                params: ["id": .string(conversation.id)]
            )
            let payload = try Self.decodePreview(value)
            previews[conversation.id] = payload.messages ?? []
            if let imported = payload.alreadyImported {
                alreadyImported[conversation.id] = imported
            }
        } catch {
            statusMessage = HermesStore.describe(error)
        }
    }

    /// Copies the conversation into Hermes and returns the new session, so the
    /// screen can jump straight into it.
    func importConversation(_ conversation: ForeignConversation) async -> SessionInfo? {
        guard importingID == nil else { return nil }
        importingID = conversation.id
        defer { importingID = nil }
        do {
            let value = try await call(
                "session.foreign.import",
                params: ["id": .string(conversation.id)]
            )
            var sessionID = conversation.id
            if let fields = value.object {
                sessionID = fields["session_id"]?.string
                    ?? fields["sessionId"]?.string
                    ?? fields["id"]?.string
                    ?? sessionID
            }
            let session = try? await client.session(id: sessionID)
            statusMessage = "已匯入對話。"
            return session
        } catch {
            statusMessage = HermesStore.describe(error)
            return nil
        }
    }

    /// The transcript of a conversation, rendered as markdown for the preview.
    func markdown(for conversation: ForeignConversation) -> String {
        let messages = previews[conversation.id] ?? []
        guard !messages.isEmpty else { return conversation.previewMarkdown }

        var lines: [String] = []
        lines.append("### \(conversation.title)")
        if let cwd = conversation.workingDirectory, !cwd.isEmpty {
            lines.append("`\(cwd)`")
        }
        lines.append("")
        for message in messages {
            let speaker = (message.role ?? "assistant").lowercased() == "user" ? "你" : "Hermes"
            lines.append("**\(speaker)**")
            lines.append("")
            lines.append(message.content ?? "")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Gateway plumbing

    private func call(_ method: String, params: [String: HermesValue]) async throws -> HermesValue {
        let socket = self.socket
        return try await withThrowingTaskGroup(of: HermesValue.self) { group in
            group.addTask { try await socket.call(method, params: params) }
            group.addTask {
                try await Task.sleep(for: .seconds(12))
                throw HermesError.transport("閘道沒有回應")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw HermesError.transport("閘道沒有回應")
            }
            return first
        }
    }

    // MARK: Decoding

    private static func decodePage(_ value: HermesValue) throws -> ForeignPagePayload {
        try decode(value)
    }

    private static func decodePreview(_ value: HermesValue) throws -> ForeignPreviewPayload {
        try decode(value)
    }

    private static func decode<T: Decodable>(_ value: HermesValue) throws -> T {
        guard let fields = value.object else {
            throw HermesError.decoding("外部對話的格式不符")
        }
        let data = try JSONSerialization.data(withJSONObject: fields.mapValues(\.foundationObject))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    private static func conversation(from row: ForeignPagePayload.Row) -> ForeignConversation {
        ForeignConversation(
            id: row.id,
            source: ForeignConversation.Source(wireValue: row.source),
            title: row.title ?? row.label ?? "未命名對話",
            workingDirectory: row.cwd,
            excerpt: row.excerpt,
            turnCount: row.turnCount ?? 0,
            modifiedAt: row.mtime.map { Date(timeIntervalSince1970: $0) }
        )
    }
}

// MARK: - JSON bridging

extension HermesValue {
    /// The value as Foundation objects, so a JSON-RPC result can go through
    /// `JSONSerialization` with its keys exactly as the gateway sent them.
    var foundationObject: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        case .array(let items): return items.map(\.foundationObject)
        case .object(let fields): return fields.mapValues(\.foundationObject)
        }
    }
}

// MARK: - View

/// Import conversations from Claude Code and Codex into Hermes.
///
/// The desktop puts a list on the left and a preview on the right. A phone
/// puts the list on one screen and the preview in a sheet, with the import
/// button in its footer where the thumb already is.
struct SessionImportView: View {

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var local = SessionImportStore()
    @State private var preview: ForeignConversation?

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                subtitle
                controls
                content
            }
        }
        .navigationTitle("匯入對話")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await local.configure(with: settings)
            await local.load()
        }
        .sheet(item: $preview) { conversation in
            NavigationStack {
                ForeignConversationPreview(conversation: conversation, store: local)
            }
        }
    }

    // MARK: - Chrome

    private var subtitle: some View {
        Text("從 Claude Code 或 Codex 匯入既有的對話紀錄。匯入後會在 Hermes 裡建立一份新的對話，來源機器的紀錄不會被改動。")
            .font(Typo.callout)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.space4)
            .padding(.top, Metrics.space3)
            .padding(.bottom, Metrics.space2)
    }

    private var controls: some View {
        VStack(spacing: Metrics.space2) {
            Picker("", selection: Bindable(local).sourceFilter) {
                ForEach(SessionImportStore.SourceFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            SearchField(text: Bindable(local).query, placeholder: "搜尋對話")
        }
        .padding(.horizontal, Metrics.space4)
        .padding(.bottom, Metrics.space3)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if local.isLoading && local.conversations.isEmpty {
            ProgressView("正在讀取外部對話…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            emptyState
        } else {
            list
        }
    }

    private var list: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { conversation in
                        row(conversation)
                    }
                } header: {
                    Text(group.label)
                        .font(Typo.caption)
                        .foregroundStyle(Palette.textTertiary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                }
            }

            if local.nextOffset != nil {
                Section {
                    Button {
                        Task { await local.loadMore() }
                    } label: {
                        HStack(spacing: 6) {
                            Spacer()
                            ProgressView().controlSize(.small)
                            Text("載入更多").font(Typo.ui)
                            Spacer()
                        }
                        .foregroundStyle(accent)
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ conversation: ForeignConversation) -> some View {
        Button {
            preview = conversation
        } label: {
            HStack(alignment: .top, spacing: 10) {
                IconTile(
                    systemImage: conversation.source == .codex
                        ? "terminal"
                        : "chevron.left.forwardslash.chevron.right",
                    colors: [accent, accent.opacity(0.6)],
                    size: 30
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.title)
                        .font(Typo.body.weight(.medium))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(conversation.source.label)
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                        Text("\(conversation.turnCount) 則對話")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                    }

                    if let cwd = conversation.workingDirectory, !cwd.isEmpty {
                        Text(cwd)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if let excerpt = conversation.excerpt, !excerpt.isEmpty {
                        Text(excerpt)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                    .padding(.top, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(
            EdgeInsets(
                top: Metrics.space2,
                leading: Metrics.space4,
                bottom: Metrics.space2,
                trailing: Metrics.space4
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            if let message = local.statusMessage {
                InlineBanner(kind: .warning, title: "讀取外部對話失敗", message: message)
                    .padding(.horizontal, Metrics.space4)
                    .padding(.bottom, Metrics.space3)
            }

            if local.conversations.isEmpty {
                EmptyStateView(
                    systemImage: "square.and.arrow.down",
                    title: "尚無可匯入的對話",
                    message: "匯入功能讀取來源電腦上的 Claude Code 與 Codex 紀錄，需要 Hermes 閘道提供外部對話 API（session.foreign.list）。目前的閘道還沒有回應這項請求，所以清單是空的。",
                    actionTitle: "重新嘗試",
                    action: { Task { await local.load() } }
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到符合的對話",
                    message: "試試其他關鍵字，或切換來源。",
                    actionTitle: "清除搜尋",
                    action: { local.query = "" }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Data

    private var filtered: [ForeignConversation] {
        var items = local.conversations
        switch local.sourceFilter {
        case .all: break
        case .claudeCode: items = items.filter { $0.source == .claudeCode }
        case .codex: items = items.filter { $0.source == .codex }
        }
        let trimmed = local.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let lowered = trimmed.lowercased()
        return items.filter {
            $0.title.lowercased().contains(lowered)
                || ($0.workingDirectory ?? "").lowercased().contains(lowered)
                || ($0.excerpt ?? "").lowercased().contains(lowered)
        }
    }

    private var groups: [ImportGroup] {
        var buckets: [String: [ForeignConversation]] = [:]
        var order: [String] = []
        for conversation in filtered {
            let label = Self.groupLabel(for: conversation.modifiedAt)
            if buckets[label] == nil {
                buckets[label] = []
                order.append(label)
            }
            buckets[label]?.append(conversation)
        }
        return order.map { ImportGroup(label: $0, items: buckets[$0] ?? []) }
    }

    private static func groupLabel(for date: Date?) -> String {
        guard let date else { return "更早" }
        // The import screen groups the recent days by name and everything
        // older by its exact day, the way it always has.
        switch SessionClock.bucket(for: date).kind {
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .thisWeek: return "本週"
        case .lastWeek, .thisMonth, .month, .monthYear: return SessionClock.dayLabel(date)
        }
    }
}

/// A date divider and the import rows under it.
private struct ImportGroup: Identifiable {
    let label: String
    let items: [ForeignConversation]

    var id: String { label }
}

// MARK: - Preview

/// The conversation's transcript, with the import button in the footer.
struct ForeignConversationPreview: View {

    let conversation: ForeignConversation
    let store: SessionImportStore

    @Environment(HermesStore.self) private var hermesStore
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { AccentOption.default.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            ScrollView {
                MarkdownText(source: store.markdown(for: conversation))
                    .padding(Metrics.space4)
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadPreview(for: conversation) }
        .safeAreaInset(edge: .bottom) { footer }
    }

    private var footer: some View {
        VStack(spacing: Metrics.space2) {
            if let imported = store.alreadyImported[conversation.id] {
                Text("這場對話已經匯入過了（\(imported)）。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                Text("匯入後會在 Hermes 裡建立一份新的對話，來源機器的紀錄不會被改動。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .multilineTextAlignment(.center)
            }

            PrimaryButton(
                title: store.importingID == conversation.id ? "匯入中…" : "匯入",
                systemImage: "square.and.arrow.down",
                accent: accent,
                isLoading: store.importingID == conversation.id
            ) {
                Task {
                    if let session = await store.importConversation(conversation) {
                        await hermesStore.openSession(session)
                        dismiss()
                    }
                }
            }
        }
        .padding(Metrics.space4)
        .background(.bar)
    }
}
