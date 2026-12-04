import Observation
import SwiftUI

// MARK: - Request

/// One tool action the agent wants the user to approve.
struct ApprovalRequest: Identifiable, Hashable {
    /// What the tool wants to touch.
    enum Target: Hashable, Identifiable {
        case command(String)
        case path(String)
        case url(String)
        case other(String)

        var id: String {
            switch self {
            case .command(let value): return "cmd:\(value)"
            case .path(let value): return "path:\(value)"
            case .url(let value): return "url:\(value)"
            case .other(let value): return "other:\(value)"
            }
        }

        var display: String {
            switch self {
            case .command(let value): return value
            case .path(let value): return value
            case .url(let value): return value
            case .other(let value): return value
            }
        }

        var symbol: String {
            switch self {
            case .command: return "terminal.fill"
            case .path: return "doc.text.fill"
            case .url: return "link"
            case .other: return "wrench.and.screwdriver.fill"
            }
        }
    }

    var id: String = UUID().uuidString
    /// The gateway's id for this prompt — the key its answer is sent with.
    var promptID: String = ""
    var sessionID: String?
    var toolName: String
    var summary: String?
    var targets: [Target] = []
    var supportsAlwaysAllow: Bool = true
    var riskNote: String?
    var requestedAt: Date = Date()

    /// The tool's own glyph, chosen the way the desktop's tool meta does.
    var symbol: String {
        let name = toolName.lowercased()
        if name.contains("shell") || name.contains("exec") || name.contains("bash") || name.contains("command") {
            return "terminal.fill"
        }
        if name.contains("write") || name.contains("edit") || name.contains("patch") {
            return "pencil.and.outline"
        }
        if name.contains("read") || name.contains("file") {
            return "doc.text.fill"
        }
        if name.contains("web") || name.contains("fetch") || name.contains("search") {
            return "globe"
        }
        if name.contains("git") {
            return "arrow.triangle.pull"
        }
        return "wrench.and.screwdriver.fill"
    }
}

extension ApprovalRequest {
    /// The card for one gateway approval prompt.
    ///
    /// `kind` selects the card: a command, a folder the sandbox wants access
    /// to, or a site it wants to reach. An absent kind means a command.
    init(request: HermesGatewaySocket.ServerRequest) {
        promptID = request.id
        sessionID = request.params["session_id"]?.string
        let kind = request.params["kind"]?.string ?? "command"
        toolName = request.params["tool_name"]?.string
            ?? (kind == "access" ? "資料夾存取" : kind == "network" ? "網路存取" : "terminal")
        summary = request.params["description"]?.string
        supportsAlwaysAllow = request.params["allow_permanent"]?.bool ?? false
        riskNote = request.params["risk"]?.string
        if let command = request.params["command"]?.string, !command.isEmpty {
            targets.append(.command(command))
        }
        if let path = request.params["path"]?.string, !path.isEmpty {
            targets.append(.path(path))
        }
        if let host = request.params["host"]?.string, !host.isEmpty {
            targets.append(.url(host))
        }
        requestedAt = Date()
    }
}

// MARK: - Queue

/// The stack of approvals still waiting for an answer.
///
/// The desktop floats these cards inside the composer; on a phone the stack is
/// the sheet's content, one card at a time, with the position of the card in
/// the stack shown in the header.
@Observable
final class ApprovalQueue {
    var requests: [ApprovalRequest] = []
    var currentIndex: Int = 0
    var denyReason: String = ""
    var isWorking: Bool = false
    var errorMessage: String?
    /// The tools the user chose to allow for good.
    var alwaysAllowedTools: Set<String> = []

    var current: ApprovalRequest? {
        guard requests.indices.contains(currentIndex) else { return nil }
        return requests[currentIndex]
    }

    var total: Int { requests.count }
    var position: Int { current == nil ? 0 : currentIndex + 1 }
    var hasPending: Bool { current != nil }
    var isEmpty: Bool { requests.isEmpty }

    func enqueue(_ request: ApprovalRequest) {
        requests.append(request)
    }

    /// Drop a card the backend settled on its own (timeout, another client
    /// answered, the turn was interrupted).
    func remove(promptID: String) {
        requests.removeAll { $0.promptID == promptID }
        if currentIndex >= requests.count {
            currentIndex = max(0, requests.count - 1)
        }
        if requests.isEmpty { resetAnswerFields() }
    }

    /// Whether this tool was allowed for good earlier in the session.
    func isAlwaysAllowed(_ toolName: String) -> Bool {
        alwaysAllowedTools.contains(toolName)
    }

    func allowAlways(_ request: ApprovalRequest) {
        alwaysAllowedTools.insert(request.toolName)
    }

    /// Drop the answered card and reveal the next one in the stack.
    func advance() {
        guard requests.indices.contains(currentIndex) else { return }
        requests.remove(at: currentIndex)
        if currentIndex >= requests.count {
            currentIndex = max(0, requests.count - 1)
        }
        resetAnswerFields()
    }

    func resetAnswerFields() {
        denyReason = ""
        errorMessage = nil
    }

    func fail(_ message: String) {
        errorMessage = message
    }
}

// MARK: - Sheet

/// The agent wants to do something — approve it, allow it for good, or deny it.
///
/// Present it with `.sheet { ApprovalSheet(queue: approvals) }`. The queue can
/// be handed in, so the chat surface can push a request the moment the gateway
/// announces one.
struct ApprovalSheet: View {
    @State private var localQueue = ApprovalQueue()

    var queue: ApprovalQueue?
    var onApprove: (ApprovalRequest, Bool) -> Void = { _, _ in }
    var onDeny: (ApprovalRequest, String) -> Void = { _, _ in }
    var onSkip: (ApprovalRequest) -> Void = { _ in }

    var body: some View {
        ApprovalSheetBody(
            queue: queue ?? localQueue,
            onApprove: onApprove,
            onDeny: onDeny,
            onSkip: onSkip
        )
    }
}

// MARK: - Body

private struct ApprovalSheetBody: View {
    @Bindable var queue: ApprovalQueue

    var onApprove: (ApprovalRequest, Bool) -> Void
    var onDeny: (ApprovalRequest, String) -> Void
    var onSkip: (ApprovalRequest) -> Void

    @Environment(\.dismiss) private var dismiss

    /// The desktop caps the deny reason at 500 characters.
    private let reasonLimit = 500

    var body: some View {
        ChatSheetScaffold(
            title: "需要你的核准",
            subtitle: "代理要執行一個工具動作，請確認後再放行。",
            accent: Primitive.blue
        ) {
            if let error = queue.errorMessage {
                InlineBanner(kind: .error, title: "送出失敗", message: error)
            }

            if let request = queue.current {
                if queue.total > 1 {
                    stackIndicator
                }
                requestCard(request)
                denyReasonField
            } else {
                emptyState
            }
        } footer: {
            if queue.current != nil {
                actionBar
            }
        }
    }

    // MARK: Pieces

    private var stackIndicator: some View {
        HStack(spacing: 7) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Primitive.blue)
            Text("第 \(queue.position) 個，共 \(queue.total) 個")
                .font(Typo.micro)
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                .fill(Primitive.blue.opacity(0.10))
        }
    }

    private func requestCard(_ request: ApprovalRequest) -> some View {
        SurfaceCard(radius: Metrics.radiusSurface) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 11) {
                    IconTile(systemImage: request.symbol, colors: [Primitive.blue, Primitive.violet], size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("代理要求執行")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                        Text(request.toolName)
                            .font(Typo.monoTitle)
                            .foregroundStyle(Palette.textPrimary)
                    }
                    Spacer(minLength: 0)
                }

                if let summary = request.summary, !summary.isEmpty {
                    Text(summary)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !request.targets.isEmpty {
                    Divider().overlay(Palette.separator)
                    Text("目標")
                        .sectionLabel()
                    ChatCodeLines(
                        lines: request.targets.map {
                            ChatCodeLines.Line(symbol: $0.symbol, text: $0.display)
                        }
                    )
                }

                if let risk = request.riskNote, !risk.isEmpty {
                    InlineBanner(kind: .warning, title: "請特別留意", message: risk)
                }
            }
        }
    }

    private var denyReasonField: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("拒絕理由")
                    .sectionLabel()
                Spacer(minLength: 8)
                Text("\(queue.denyReason.count) / \(reasonLimit)")
                    .font(Typo.monoSmall)
                    .foregroundStyle(
                        queue.denyReason.count >= reasonLimit ? Palette.badgeRed : Palette.textTertiary
                    )
            }

            TextField("說明為什麼拒絕（選填）…", text: $queue.denyReason, axis: .vertical)
                .font(Typo.field)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2...5)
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
                .onChange(of: queue.denyReason) { _, newValue in
                    if newValue.count > reasonLimit {
                        queue.denyReason = String(newValue.prefix(reasonLimit))
                    }
                }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "checkmark.shield.fill",
            title: "沒有待處理的核准",
            message: "代理要求的操作都已經處理完成，可以回到對話。"
        )
    }

    private var actionBar: some View {
        ChatSheetFooter {
            HStack(spacing: 10) {
                PrimaryButton(
                    title: "核准",
                    systemImage: "checkmark",
                    accent: Primitive.blue,
                    isLoading: queue.isWorking
                ) {
                    approve(always: false)
                }

                if let request = queue.current, request.supportsAlwaysAllow {
                    SecondaryButton(
                        title: "永遠允許",
                        systemImage: "infinity"
                    ) {
                        approve(always: true)
                    }
                }
            }

            HStack(spacing: 10) {
                SecondaryButton(
                    title: "拒絕",
                    systemImage: "xmark",
                    role: .destructive
                ) {
                    deny()
                }

                SecondaryButton(
                    title: "略過",
                    systemImage: "chevron.forward"
                ) {
                    skip()
                }
            }
        }
    }

    // MARK: Actions

    private func approve(always: Bool) {
        guard let request = queue.current else { return }
        queue.isWorking = true
        onApprove(request, always)
        queue.isWorking = false
        queue.advance()
    }

    private func deny() {
        guard let request = queue.current else { return }
        let reason = queue.denyReason.trimmingCharacters(in: .whitespacesAndNewlines)
        queue.isWorking = true
        onDeny(request, reason)
        queue.isWorking = false
        queue.advance()
    }

    private func skip() {
        guard let request = queue.current else { return }
        onSkip(request)
        queue.advance()
        if queue.isEmpty {
            dismiss()
        }
    }
}
