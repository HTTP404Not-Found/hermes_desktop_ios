import Observation
import SwiftUI

// MARK: - Derived status

/// One item of the agent's todo list.
struct SessionTodo: Identifiable, Hashable {
    var id: String
    var title: String
    var isDone: Bool
}

/// A delegated sub-agent the session is running.
struct SubagentStatus: Identifiable, Hashable {
    var id: String
    var name: String
    var toolName: String
    var state: HermesToolCall.State
    var snippet: String
}

// MARK: - Model

/// The state the session controls own — goal, heartbeat, loop — plus the rows
/// the user has dismissed.
@Observable
final class SessionStatusModel {
    var goal: String = ""
    var goalDraft: String = ""
    var isHeartbeatEnabled: Bool = false
    var isLoopEnabled: Bool = false
    var completedTodoIDs: Set<String> = []
    var expandedSubagentIDs: Set<String> = []
    var dismissedItemIDs: Set<String> = []

    func toggleTodo(_ todo: SessionTodo) {
        if completedTodoIDs.contains(todo.id) {
            completedTodoIDs.remove(todo.id)
        } else {
            completedTodoIDs.insert(todo.id)
        }
    }

    func isTodoDone(_ todo: SessionTodo) -> Bool {
        completedTodoIDs.contains(todo.id) || todo.isDone
    }

    func toggleSubagent(_ id: String) {
        if expandedSubagentIDs.contains(id) {
            expandedSubagentIDs.remove(id)
        } else {
            expandedSubagentIDs.insert(id)
        }
    }

    func dismiss(_ id: String) {
        dismissedItemIDs.insert(id)
    }

    func isDismissed(_ id: String) -> Bool {
        dismissedItemIDs.contains(id)
    }
}

// MARK: - Sheet

/// "Hermes 現在在做什麼" — the live strip above the composer, expanded into a
/// full screen on a phone.
///
/// Present it with `.sheet { SessionStatusSheet() }` and a `.large` detent: it
/// is the main way to watch a long turn from a phone.
struct SessionStatusSheet: View {
    @State private var localModel = SessionStatusModel()

    var model: SessionStatusModel?

    var body: some View {
        SessionStatusBody(model: model ?? localModel)
    }
}

// MARK: - Body

private struct SessionStatusBody: View {
    @Bindable var model: SessionStatusModel

    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var showPreview = false

    var body: some View {
        ChatSheetScaffold(
            title: "Hermes 現在在做什麼",
            subtitle: "待辦、程式碼狀態、子代理、會話控制與預覽項目。",
            accent: Primitive.blue
        ) {
            if let error = store.lastError {
                InlineBanner(kind: .error, title: "發生錯誤", message: error)
            }

            if store.connection == .connecting {
                loadingState
            } else if isIdle {
                idleState
            } else {
                liveHeader
                todoSection
                codingSection
                subagentSection
                controlSection
                previewSection
            }
        } footer: {
            ChatSheetFooter {
                SecondaryButton(title: "關閉", systemImage: "chevron.down") {
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $showPreview) {
            PreviewPane()
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: Derived data

    private var todos: [SessionTodo] {
        let items = SessionStatusDerivation.todos(from: store.turns)
        return items.filter { !model.isDismissed("todo:\($0.id)") }
    }

    private var subagents: [SubagentStatus] {
        let items = SessionStatusDerivation.subagents(from: store.turns)
        return items.filter { !model.isDismissed("sub:\($0.id)") }
    }

    private var changedFiles: [String] {
        SessionStatusDerivation.changedFiles(in: store.turns)
            .filter { !model.isDismissed("file:\($0)") }
    }

    private var isIdle: Bool {
        !store.isStreaming
            && store.activeToolCalls.isEmpty
            && store.pendingReasoning.isEmpty
            && todos.isEmpty
            && subagents.isEmpty
            && store.previewArtifacts.isEmpty
    }

    private var runningTool: HermesToolCall? {
        store.activeToolCalls.first { $0.state == .running } ?? store.activeToolCalls.last
    }

    // MARK: Pieces

    private var liveHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if store.isStreaming {
                    PulseBars(tint: Primitive.blue)
                } else {
                    StatusDot(color: Palette.textTertiary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.isStreaming ? "執行中" : "閒置")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text(summaryLine)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
                Spacer(minLength: 0)
                if !store.activeToolCalls.isEmpty {
                    StatusChip(text: "\(store.activeToolCalls.count) 個工具", kind: .running)
                }
            }

            if !store.pendingReasoning.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("思考中", systemImage: "brain.head.profile")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                    Text(store.pendingReasoning)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.textTertiary.opacity(0.08))
                }
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .fill(Palette.elevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }

    private var summaryLine: String {
        if let tool = runningTool {
            return "正在執行 \(tool.name)"
        }
        if store.isStreaming {
            return "正在回應"
        }
        return "等待你的下一句話"
    }

    private var todoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("待辦", subtitle: todos.isEmpty ? nil : "\(todoProgressText) 完成")

            if todos.isEmpty {
                sectionHint("目前沒有待辦事項。")
            } else {
                VStack(spacing: 0) {
                    ForEach(todos) { todo in
                        todoRow(todo)
                        if todo.id != todos.last?.id {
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
    }

    private func todoRow(_ todo: SessionTodo) -> some View {
        let done = model.isTodoDone(todo)
        return HStack(alignment: .top, spacing: 11) {
            Button {
                model.toggleTodo(todo)
            } label: {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(done ? Palette.badgeGreen : Palette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(done ? "標記為未完成" : "標記為完成")

            Text(todo.title)
                .font(Typo.callout)
                .foregroundStyle(done ? Palette.textTertiary : Palette.textPrimary)
                .strikethrough(done, color: Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.dismiss("todo:\(todo.id)")
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("隱藏這個待辦")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var todoProgressText: String {
        let done = todos.filter { model.isTodoDone($0) }.count
        return "\(done) / \(todos.count)"
    }

    private var codingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("程式碼狀態")

            if changedFiles.isEmpty {
                sectionHint("這個回合還沒有動到任何檔案。")
            } else {
                VStack(spacing: 0) {
                    ForEach(changedFiles, id: \.self) { path in
                        HStack(alignment: .top, spacing: 11) {
                            ChatStatusRow(
                                systemImage: "doc.text.fill",
                                title: (path as NSString).lastPathComponent,
                                subtitle: path,
                                tint: Primitive.blue
                            ) {
                                Button {
                                    model.dismiss("file:\(path)")
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(Palette.textTertiary)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("隱藏這個檔案")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)

                        if path != changedFiles.last {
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
    }

    private var subagentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("子代理", subtitle: subagents.isEmpty ? nil : "\(subagents.count) 個")

            if subagents.isEmpty {
                sectionHint("目前沒有派出子代理。")
            } else {
                VStack(spacing: 0) {
                    ForEach(subagents) { subagent in
                        VStack(alignment: .leading, spacing: 10) {
                            ChatStatusRow(
                                systemImage: "person.2.fill",
                                title: subagent.name,
                                subtitle: subagent.toolName,
                                tint: Primitive.violet,
                                isBusy: subagent.state == .running
                            ) {
                                HStack(spacing: 6) {
                                    Button {
                                        model.toggleSubagent(subagent.id)
                                    } label: {
                                        Text(model.expandedSubagentIDs.contains(subagent.id) ? "收合" : "紀錄")
                                            .font(Typo.micro)
                                            .foregroundStyle(Primitive.blue)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background {
                                                RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                                    .fill(Primitive.blue.opacity(0.12))
                                            }
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        model.dismiss("sub:\(subagent.id)")
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Palette.textTertiary)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("隱藏這個子代理")
                                }
                            }

                            if model.expandedSubagentIDs.contains(subagent.id) {
                                ChatCodeLines(
                                    lines: [
                                        ChatCodeLines.Line(
                                            symbol: "text.alignleft",
                                            text: subagent.snippet.isEmpty ? "（還沒有輸出）" : subagent.snippet
                                        )
                                    ]
                                )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)

                        if subagent.id != subagents.last?.id {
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
    }

    private var controlSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("會話控制")

            VStack(alignment: .leading, spacing: 14) {
                goalControl
                Divider().overlay(Palette.separator)
                toggleControl(
                    systemImage: "waveform.path.ecg",
                    title: "心跳",
                    subtitle: "讓 Hermes 定期回報這個回合的進度。",
                    isOn: $model.isHeartbeatEnabled
                )
                Divider().overlay(Palette.separator)
                toggleControl(
                    systemImage: "arrow.triangle.2.circlepath",
                    title: "迴圈",
                    subtitle: "重複執行同一件事，直到你把它關掉。",
                    isOn: $model.isLoopEnabled
                )
                Divider().overlay(Palette.separator)
                toggleControl(
                    systemImage: "bolt.fill",
                    title: "YOLO",
                    subtitle: globalYoloOn ? "全域 YOLO 已開啟，這個對話本來就繞過核准。" : "跳過這個對話的工具核准，讓它直接執行。",
                    isOn: yoloBinding
                )
                .disabled(globalYoloOn)
            }
            .padding(12)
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

    private var goalControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("目標", systemImage: "target")
                .font(Typo.ui).fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)

            TextField("這個回合要達成什麼？", text: $model.goalDraft, axis: .vertical)
                .font(Typo.field)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1...4)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.sunken)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                }

            HStack(spacing: 10) {
                Button {
                    model.goal = model.goalDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                } label: {
                    Label("設定目標", systemImage: "checkmark")
                        .font(Typo.micro)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                .fill(Primitive.blue)
                        }
                }
                .buttonStyle(.plain)
                .disabled(model.goalDraft.trimmingCharacters(in: .whitespacesAndNewlines) == model.goal)
                .opacity(
                    model.goalDraft.trimmingCharacters(in: .whitespacesAndNewlines) == model.goal
                        ? Metrics.disabledOpacity : 1
                )

                if !model.goal.isEmpty {
                    Text("目前：\(model.goal)")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// The YOLO switch reads and writes the store's per-session bypass state.
    private var yoloBinding: Binding<Bool> {
        Binding(
            get: {
                guard let id = store.currentSessionID else { return false }
                return store.sessionYolo[id] ?? false
            },
            set: { newValue in
                Task { _ = await store.setSessionYolo(enabled: newValue) }
            }
        )
    }

    /// Whether the global bypass is on, which makes this switch moot.
    private var globalYoloOn: Bool {
        guard let id = store.currentSessionID else { return false }
        return store.sessionApprovalMode[id] == "off"
    }

    private func toggleControl(
        systemImage: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            ChatStatusRow(
                systemImage: systemImage,
                title: title,
                subtitle: subtitle,
                tint: Primitive.violet
            ) {
                EmptyView()
            }
        }
        .tint(Primitive.blue)
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                "預覽項目",
                subtitle: store.previewArtifacts.isEmpty ? nil : "\(store.previewArtifacts.count) 個"
            )

            if store.previewArtifacts.isEmpty {
                sectionHint("還沒有可以預覽的項目。")
            } else {
                VStack(spacing: 0) {
                    ForEach(store.previewArtifacts) { artifact in
                        ChatStatusRow(
                            systemImage: symbol(for: artifact.kind),
                            title: artifact.title,
                            subtitle: artifact.url?.absoluteString ?? artifact.language,
                            tint: Primitive.green
                        ) {
                            Button {
                                showPreview = true
                            } label: {
                                Text("開啟")
                                    .font(Typo.micro)
                                    .foregroundStyle(Primitive.blue)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background {
                                        RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                                            .fill(Primitive.blue.opacity(0.12))
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if artifact.id != store.previewArtifacts.last?.id {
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
    }

    private func sectionHint(_ text: String) -> some View {
        Text(text)
            .font(Typo.meta)
            .foregroundStyle(Palette.textTertiary)
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(Palette.elevated)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
            }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text("正在連線 Hermes 伺服器…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var idleState: some View {
        EmptyStateView(
            systemImage: "moon.zzz.fill",
            title: "Hermes 現在閒著",
            message: "開始一個回合之後，待辦、子代理與預覽項目會出現在這裡。"
        )
    }

    private func symbol(for kind: PreviewArtifact.Kind) -> String {
        switch kind {
        case .web: return "globe"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .diff: return "arrow.left.arrow.right"
        case .markdown: return "doc.richtext"
        case .image: return "photo"
        }
    }
}

// MARK: - Derivation

/// Reads the live session out of the transcript.
///
/// The desktop keeps todos, subagents and the coding state in gateway events;
/// the phone derives them from the tool calls the transcript already carries,
/// so the panel works with the data the app has today.
enum SessionStatusDerivation {

    /// The agent's todo list, taken from the most recent todo tool call.
    static func todos(from turns: [HermesTurn]) -> [SessionTodo] {
        for turn in turns.reversed() {
            for call in turn.toolCalls.reversed() where call.name.lowercased().contains("todo") {
                guard let arguments = call.arguments else { continue }
                for key in ["todos", "todo", "items", "list"] {
                    guard let value = arguments[key] else { continue }
                    if case .array(let entries) = value {
                        let parsed = entries.compactMap(parseTodo)
                        if !parsed.isEmpty { return parsed }
                    }
                }
            }
        }
        return []
    }

    /// Sub-agent calls the session started, with the head of their transcript.
    static func subagents(from turns: [HermesTurn]) -> [SubagentStatus] {
        var result: [SubagentStatus] = []
        for turn in turns {
            for call in turn.toolCalls {
                guard isSubagentTool(call.name) else { continue }
                let output = turn.toolResults[call.id]?.output ?? ""
                result.append(
                    SubagentStatus(
                        id: call.id,
                        name: subagentName(for: call) ,
                        toolName: call.name,
                        state: call.state,
                        snippet: snippet(from: output)
                    )
                )
            }
        }
        return result
    }

    /// The files the agent wrote or patched during the session.
    static func changedFiles(in turns: [HermesTurn]) -> [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for turn in turns {
            for call in turn.toolCalls {
                let name = call.name.lowercased()
                let touchesFiles = name.contains("write")
                    || name.contains("edit")
                    || name.contains("patch")
                    || name.contains("apply")
                guard touchesFiles, let arguments = call.arguments else { continue }
                for key in ["path", "file_path", "file", "filename"] {
                    guard let path = stringValue(arguments[key]), !path.isEmpty else { continue }
                    if seen.insert(path).inserted {
                        ordered.append(path)
                    }
                }
            }
        }
        return ordered
    }

    // MARK: Helpers

    private static func isSubagentTool(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.contains("delegate")
            || lowered.contains("agent")
            || lowered.contains("subagent")
            || lowered.contains("spawn")
    }

    private static func subagentName(for call: HermesToolCall) -> String {
        guard let arguments = call.arguments else { return call.name }
        for key in ["agent", "name", "profile", "subagent", "task"] {
            if let value = stringValue(arguments[key]), !value.isEmpty {
                return value
            }
        }
        return call.name
    }

    private static func parseTodo(_ value: HermesValue) -> SessionTodo? {
        switch value {
        case .string(let text):
            guard !text.isEmpty else { return nil }
            return SessionTodo(id: text, title: text, isDone: false)
        case .object(let fields):
            let title = stringValue(fields["content"])
                ?? stringValue(fields["title"])
                ?? stringValue(fields["text"])
                ?? stringValue(fields["task"])
            guard let title, !title.isEmpty else { return nil }
            let done = boolValue(fields["completed"])
                ?? boolValue(fields["done"])
                ?? (stringValue(fields["status"]) == "completed")
            return SessionTodo(id: title, title: title, isDone: done)
        default:
            return nil
        }
    }

    private static func stringValue(_ value: HermesValue?) -> String? {
        guard let value else { return nil }
        if case .string(let text) = value { return text }
        return nil
    }

    private static func boolValue(_ value: HermesValue?) -> Bool? {
        guard let value else { return nil }
        if case .bool(let flag) = value { return flag }
        return nil
    }

    /// The first few lines of a tool's output — enough to recognise the turn.
    private static func snippet(from output: String) -> String {
        let lines = output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .prefix(4)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.joined(separator: "\n")
    }
}
