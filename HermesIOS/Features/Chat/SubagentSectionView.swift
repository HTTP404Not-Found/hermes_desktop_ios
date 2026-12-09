import SwiftUI

/// The collapsible subagent block that sits above the composer.
///
/// Ported from the desktop's `SubagentSection`
/// (apps/desktop/src/app/chat/composer/status-stack/subagent-section.tsx) and
/// the group chrome it sits in
/// (apps/desktop/src/components/chat/status-section.tsx).
///
/// The desktop's section has no overflow menu: `SubagentSection` passes no
/// `accessory` to `StatusSection`, so there is nothing to put behind a
/// "more" button. Only what the desktop actually draws is drawn here — the
/// caret, the agent glyph, the count, the rows, and the controls a row opens.
struct SubagentSectionView: View {
    /// Every run the session knows about. Only the queued and running ones
    /// are counted and shown, the way the desktop's `live` filter works.
    var subagents: [HermesSubagent]
    var accent: Color = Primitive.violet
    /// The session the runs belong to; the control RPCs address it.
    var sessionID: String? = nil
    /// The branch each run worked in, keyed by the run's id.
    ///
    /// The desktop reads it from the `session.worktrees` RPC and shows it as a
    /// chip beside the timer (apps/desktop/src/app/chat/composer/status-stack/
    /// subagent-section.tsx, `branchOf`).
    var branches: [String: String] = [:]

    @Environment(HermesStore.self) private var store

    @State private var isExpanded = false
    /// The run whose detail is open, if any.
    @State private var selectedID: String?
    /// What the reader has typed into the steer box.
    @State private var steerDraft = ""
    /// The reply to the last steer or stop request.
    @State private var feedback: String?
    @State private var feedbackFailed = false
    @State private var isPending = false
    /// The transcript of each run whose detail has been opened.
    @State private var transcripts: [String: TranscriptState] = [:]

    /// The runs that are still going.
    private var live: [HermesSubagent] {
        subagents.filter { $0.status.isActive }
    }

    /// The runs, with the ones a run spawned nested under it.
    ///
    /// The desktop builds the same tree
    /// (apps/desktop/src/store/subagents.ts, `buildSubagentTree`).
    private var roots: [HermesSubagentNode] {
        HermesSubagentTree.build(live)
    }

    /// True when at least one run is actually running, not merely queued.
    private var hasRunning: Bool {
        live.contains { $0.status == .running }
    }

    var body: some View {
        if live.isEmpty {
            // The desktop returns nothing at all when no run is live: the
            // block disappears as the count falls.
            EmptyView()
        } else {
            card
        }
    }

    // MARK: - Pieces

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                Divider()
                    .overlay(Palette.separator)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(roots) { node in
                        treeRow(node, depth: 0)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.fill8)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }

    /// The header: caret, agent glyph, count, and the live indicator.
    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                Image(systemName: "person.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text("\(live.count) 個子代理")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 4)
                if hasRunning {
                    PulseBars(tint: accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(live.count) 個子代理")
        .accessibilityHint(isExpanded ? "收合子代理清單" : "展開子代理清單")
    }

    /// One run: the task, what it is doing, how long it has been at it.
    ///
    /// Tapping the row opens the run's detail, the way the desktop opens the
    /// steer box and the transcript under the row.
    private func row(for item: HermesSubagent) -> some View {
        Button {
            selectedID = selectedID == item.id ? nil : item.id
            feedback = nil
        } label: {
            HStack(alignment: .top, spacing: 8) {
                PulseBars(tint: accent)
                    .frame(width: 14, height: 14)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.goal)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    // The run's newest line of activity. The desktop's
                    // shelf row carries one line too
                    // (apps/desktop/src/app/chat/composer/status-stack/subagent-section.tsx,
                    // `presentRow`); the longer activity list belongs to the
                    // detail below.
                    Text(activityText(for: item))
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.status.label)
                        .font(Typo.micro)
                        .foregroundStyle(statusTint(for: item.status))
                    HStack(spacing: 5) {
                        // The branch the run worked in, when the gateway
                        // reports one (the desktop's branch chip).
                        if let branch = branches[item.id] {
                            Text(branch)
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                        }
                        elapsed(for: item)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.goal)
        .accessibilityHint(selectedID == item.id ? "收合子代理詳情" : "展開子代理詳情")
    }

    /// A run and the runs it spawned, drawn as a tree.
    ///
    /// The desktop nests a child under the run that spawned it and recurses
    /// (apps/desktop/src/app/agents/index.tsx, `SubagentRow`).
    private func treeRow(_ node: HermesSubagentNode, depth: Int) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 0) {
                row(for: node.run)
                    .padding(.leading, CGFloat(depth) * 16)
                if selectedID == node.run.id {
                    detail(for: node.run)
                        .padding(.leading, CGFloat(depth) * 16)
                }
                ForEach(node.children) { child in
                    treeRow(child, depth: depth + 1)
                }
            }
        )
    }

    /// The detail under an open row: the steer box, the stop button and the
    /// run's own transcript.
    ///
    /// This is the desktop's `SubagentControls` and `SubagentTranscript`
    /// (apps/desktop/src/app/chat/composer/status-stack/).
    @ViewBuilder
    private func detail(for item: HermesSubagent) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SubagentRunFacts(item: item)

            HStack(spacing: 6) {
                TextField("給它一個方向…", text: $steerDraft)
                    .textFieldStyle(.plain)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                    }
                    .disabled(isPending)
                    .submitLabel(.send)
                    .onSubmit { steer(item) }

                Button("引導") { steer(item) }
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textSecondary)
                    .disabled(isPending || steerDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("停止") { interrupt(item) }
                    .font(Typo.micro)
                    .foregroundStyle(Palette.danger)
                    .disabled(isPending)
            }

            if let feedback {
                Text(feedback)
                    .font(Typo.micro)
                    .foregroundStyle(feedbackFailed ? Palette.badgeRed : Palette.textSecondary)
            }

            transcript(for: item)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    /// The run's own transcript, fetched over the `subagent.tail` RPC.
    @ViewBuilder
    private func transcript(for item: HermesSubagent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("完整記錄")
                .font(Typo.micro)
                .foregroundStyle(Palette.textSecondary)
            switch transcripts[item.id] ?? .loading {
            case .loading:
                Text("正在讀取…")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            case .unavailable:
                Text("這個子代理沒有可讀的記錄。")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            case .ready(let text, let truncated):
                if truncated {
                    Text("記錄過長，只顯示最後的部分。")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                }
                ScrollView {
                    Text(text)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 180)
            }
        }
        .task(id: transcriptKey(for: item)) {
            await loadTranscript(for: item)
        }
    }

    /// Send the run a direction while it works.
    private func steer(_ item: HermesSubagent) {
        let text = steerDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let sessionID else { return }
        isPending = true
        Task {
            let queued = await store.steerSubagent(item.id, text: text, sessionID: sessionID)
            feedbackFailed = !queued
            feedback = queued ? "已排入它的收件匣。" : "這個子代理沒有接受請求。"
            if queued { steerDraft = "" }
            isPending = false
        }
    }

    /// Stop the run.
    private func interrupt(_ item: HermesSubagent) {
        guard let sessionID else { return }
        isPending = true
        Task {
            let stopped = await store.interruptSubagent(item.id, sessionID: sessionID)
            feedbackFailed = !stopped
            feedback = stopped ? "已要求停止。" : "這個子代理沒有接受請求。"
            isPending = false
        }
    }

    /// Ask the gateway for the run's transcript.
    private func loadTranscript(for item: HermesSubagent) async {
        guard let sessionID else { return }
        transcripts[item.id] = .loading
        guard let result = await store.subagentTranscript(item.id, sessionID: sessionID) else {
            transcripts[item.id] = .unavailable
            return
        }
        transcripts[item.id] = .ready(result.text, result.truncated)
    }

    /// The transcript is refetched when the run says something new.
    private func transcriptKey(for item: HermesSubagent) -> String {
        "\(item.id):\(item.updatedAt.timeIntervalSince1970)"
    }

    private enum TranscriptState {
        case loading
        case unavailable
        case ready(String, Bool)
    }

    /// The newest line of the run's own activity — the tool summary most of
    /// the time — or a placeholder while the run has not said anything yet.
    private func activityText(for item: HermesSubagent) -> String {
        if let text = item.latestActivityText, !text.isEmpty {
            return text
        }
        return item.status == .queued ? "排隊中" : "等待活動"
    }

    /// How long the run has been going, counting once a second.
    private func elapsed(for item: HermesSubagent) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(HermesSubagent.formatElapsed(item.elapsedSeconds(at: context.date)))
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textTertiary)
                .monospacedDigit()
        }
    }

    private func statusTint(for status: HermesSubagentStatus) -> Color {
        switch status {
        case .running: return accent
        case .queued: return Palette.textTertiary
        case .completed: return Palette.badgeGreen
        case .failed: return Palette.badgeRed
        case .interrupted: return Palette.badgeAmber
        }
    }
}

extension SubagentSectionView {
    /// Build the section from a session's roster.
    init(roster: HermesSubagentRoster, accent: Color = Primitive.violet) {
        self.init(subagents: roster.items, accent: accent)
    }
}

extension HermesSubagentStatus {
    /// The status in the words the reader sees.
    var label: String {
        switch self {
        case .completed: return "已完成"
        case .failed: return "失敗"
        case .interrupted: return "已中斷"
        case .queued: return "排隊中"
        case .running: return "執行中"
        }
    }
}
