import SwiftUI

/// One turn in the transcript.
struct MessageRow: View {
    var turn: HermesTurn
    var accent: Color = Primitive.blue

    @Environment(HermesStore.self) private var store

    var body: some View {
        // A background process is a machine notice, whatever role the wire
        // gave it: the desktop forces these to the system path and draws them
        // as an expandable line (apps/desktop/src/lib/chat-messages/hydration.ts:179-201).
        // Checking it first means the card shows either way.
        if let process = turn.backgroundProcess {
            BackgroundProcessView(process: process, accent: accent)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            switch turn.role {
            case .user:
                userTurn
                    .modifier(MessageActionMenu(turn: turn))
            case .assistant:
                assistantTurn
                    .modifier(MessageActionMenu(turn: turn))
            case .system:
                systemNote
            case .tool:
                toolTurn
            }
        }
    }

    // MARK: - Roles

    /// The files this answer delivered with `MEDIA:` tags.
    private var deliverables: [String] {
        MediaTags.values(in: turn.text)
    }

    /// The answer without those tags — the cards carry them. While the turn
    /// streams there is no card yet, so the text stays as it is.
    private var prose: String {
        guard !isStreamingTurn, !deliverables.isEmpty else { return turn.text }
        return MediaTags.stripping(turn.text)
    }

    private var isStreamingTurn: Bool {
        store.isStreaming && store.turns.last?.id == turn.id
    }

    private var userTurn: some View {
        HStack {
            Spacer(minLength: 44)
            VStack(alignment: .trailing, spacing: 4) {
                Text(turn.text)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                            .fill(accent.opacity(0.14))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                            .strokeBorder(accent.opacity(0.22), lineWidth: Metrics.hairline)
                    }

                if !turn.reactions.isEmpty {
                    ReactionBadges(reactions: turn.reactions) { emoji in
                        Task { await store.reactToMessage(turnID: turn.id, emoji: emoji) }
                    }
                }
            }
        }
    }

    private var assistantTurn: some View {
        HStack(alignment: .top, spacing: 10) {
            InitialsAvatar(name: "Hermes", size: 26, seed: 7)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 10) {
                if !turn.reasoning.isEmpty {
                    ThinkingView(text: turn.reasoning)
                }

                if turn.text.isEmpty {
                    if turn.toolCalls.isEmpty {
                        PulseBars(tint: accent)
                    }
                } else {
                    MarkdownText(source: prose)
                }

                if !turn.reactions.isEmpty {
                    ReactionBadges(reactions: turn.reactions) { emoji in
                        Task { await store.reactToMessage(turnID: turn.id, emoji: emoji) }
                    }
                }

                // A file the answer delivered, as the desktop's card. A turn
                // that is still streaming can hold half a path, so it waits.
                if !isStreamingTurn {
                    ForEach(deliverables, id: \.self) { path in
                        FileAttachmentCard(path: path)
                    }
                }

                ForEach(turn.toolCalls) { call in
                    ToolCallCard(call: call, accent: accent)
                    if let result = turn.toolResults[call.id] {
                        ToolResultView(result: result)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var systemNote: some View {
        Text(turn.text)
            .font(Typo.meta)
            .foregroundStyle(Palette.textTertiary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 4)
    }

    /// A stored tool row whose call is not on the page. It reads as the tool
    /// call it is, not as the JSON the gateway stored.
    private var toolTurn: some View {
        HStack(alignment: .top, spacing: 10) {
            InitialsAvatar(name: "Hermes", size: 26, seed: 7)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(turn.toolCalls) { call in
                    ToolCallCard(call: call, accent: accent)
                    if let result = turn.toolResults[call.id] {
                        ToolResultView(result: result)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Tool call card

/// The inline row a tool call renders as: name, live state, expandable output.
struct ToolCallCard: View {
    var call: HermesToolCall
    var accent: Color = Primitive.blue

    @State private var expanded = false

    private var stateTint: Color {
        switch call.state {
        case .pending: return Palette.textTertiary
        case .running: return Primitive.blue
        case .succeeded: return Palette.badgeGreen
        case .failed: return Palette.badgeRed
        }
    }

    private var stateLabel: String {
        switch call.state {
        case .pending: return "等待中"
        case .running: return "執行中"
        case .succeeded: return "完成"
        case .failed: return "失敗"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(stateTint)
                        .frame(width: 18)

                    Text(call.name)
                        .font(Typo.monoTitle)
                        .foregroundStyle(Palette.textPrimary)

                    if call.state == .running {
                        PulseBars(tint: stateTint)
                    }

                    Spacer(minLength: 6)

                    Text(stateLabel)
                        .font(Typo.micro)
                        .foregroundStyle(stateTint)

                    if let duration = call.duration {
                        Text(String(format: "%.1fs", duration))
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded, let arguments = call.arguments, !arguments.isEmpty {
                Divider().overlay(Palette.separator)
                Text(arguments.map { "\($0.key): \($0.value.displayString)" }.joined(separator: "\n"))
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
            }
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

    private var symbol: String {
        switch call.state {
        case .pending: return "clock"
        case .running: return "arrow.triangle.2.circlepath"
        case .succeeded: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        }
    }
}

// MARK: - Tool result

struct ToolResultView: View {
    var result: HermesToolResult

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: result.isError ? "exclamationmark.triangle.fill" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(result.isError ? Palette.badgeRed : Palette.textTertiary)
                        .rotationEffect(.degrees(expanded && !result.isError ? 90 : 0))
                    Text(result.isError ? "工具回報錯誤" : "工具輸出")
                        .font(Typo.micro)
                        .foregroundStyle(result.isError ? Palette.badgeRed : Palette.textTertiary)
                    // The headline is what the tool actually produced — the
                    // page it read, the file it wrote. Without it the row
                    // says only "工具輸出" and the user has to open it to
                    // learn anything.
                    if let headline = result.headline, !headline.isEmpty {
                        Text(headline)
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(readableOutput)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.leading, 8)
    }

    /// The output as prose where possible.
    ///
    /// A tool that answers with a document — `web_extract` returns a list of
    /// pages, the terminal a `{"output": …}` envelope — used to dump the whole
    /// JSON into the transcript. The readable text is pulled out of it, and the
    /// document stays one tap away.
    private var readableOutput: String {
        let raw = ToolOutput.untrustedPayload(result.output) ?? result.output
        guard !raw.isEmpty else { return "（無輸出）" }
        let text: String
        if let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) {
            text = ToolOutput.readableText(object) ?? raw
        } else {
            text = raw
        }
        // A tool that dumped a whole directory must not flood the transcript.
        let limit = 20_000
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n…（另有 \(text.count - limit) 個字元未顯示）"
    }
}

// MARK: - Thinking

/// The agent's reasoning, collapsed by default.
struct ThinkingView: View {
    var text: String

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "brain.head.profile")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.textTertiary)
                    Text("思考過程")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.textTertiary.opacity(0.07))
        }
    }
}
