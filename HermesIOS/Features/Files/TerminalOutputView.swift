import SwiftUI
import UIKit

/// What the agent's shell printed, as a read-only transcript.
///
/// The desktop runs a real terminal rail; a phone cannot host a PTY, so this is
/// the transcript of the commands the agent ran inside the workspace: the
/// command line, both streams, the exit code and how long it took.
struct TerminalOutputView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var terminal = TerminalOutputStore()
    @State private var onlyFailed = false

    private var accent: Color { settings.accent.fill }

    /// The session whose commands this screen shows: the open one, else the
    /// most recent one — the same choice the review pane makes.
    private var recentSessionID: String? {
        if let current = store.currentSessionID { return current }
        return store.sessions
            .filter { !($0.archived ?? false) }
            .sorted { ($0.lastActive ?? .distantPast) > ($1.lastActive ?? .distantPast) }
            .first?.id
    }

    private var runs: [TerminalRun] {
        onlyFailed
            ? terminal.runs.filter { !$0.succeeded && $0.exitCode != nil }
            : terminal.runs
    }

    var body: some View {
        content
            .navigationTitle("終端")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            // Keyed on the session: the workspace tab draws before the session
            // list arrives, so a plain `.task` would read a nil id and never
            // retry, leaving the transcript permanently empty.
            .task(id: recentSessionID) {
                terminal.sync(with: store.turns)
                if terminal.runs.isEmpty {
                    await terminal.load(sessionID: recentSessionID, settings: settings)
                }
            }
            .onChange(of: store.turns) { _, turns in
                terminal.sync(with: turns)
            }
            .sheet(item: Binding(
                get: { terminal.selectedRunID.map { TerminalRunID(id: $0) } },
                set: { terminal.selectedRunID = $0?.id }
            )) { wrapper in
                NavigationStack {
                    TerminalRunScreen(runID: wrapper.id, terminal: terminal)
                }
            }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.turns.isEmpty {
            EmptyStateView(
                systemImage: "terminal",
                title: "還沒有終端輸出",
                message: "終端記錄跟著開啟的對話。開一場對話，這裡就會列出代理執行過的指令。",
                actionTitle: recentSessionID == nil ? nil : "開啟最近的對話",
                action: recentSessionID == nil ? nil : { openRecent() }
            )
        } else if runs.isEmpty {
            EmptyStateView(
                systemImage: "checkmark.circle",
                title: "沒有失敗的指令",
                message: "目前為止執行的指令都成功結束。"
            )
        } else {
            list
        }
    }

    private var list: some View {
        List {
            ForEach(runs) { run in
                Button {
                    terminal.selectedRunID = run.id
                } label: {
                    TerminalRunRow(run: run)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = run.command
                    } label: {
                        Label("複製指令", systemImage: "doc.on.doc")
                    }
                    if run.hasOutput {
                        Button {
                            UIPasteboard.general.string = [run.stdout, run.stderr]
                                .filter { !$0.isEmpty }
                                .joined(separator: "\n")
                        } label: {
                            Label("複製輸出", systemImage: "text.alignleft")
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// Open the conversation the terminal is scoped to, which fills the
    /// transcript from that session's tool calls.
    private func openRecent() {
        guard let id = recentSessionID,
              let session = store.sessions.first(where: { $0.id == id })
        else { return }
        Task {
            await store.openSession(session)
            terminal.sync(with: store.turns)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Toggle("只顯示失敗", isOn: $onlyFailed)
                if terminal.runningCount > 0 {
                    Text("執行中：\(terminal.runningCount)")
                }
                if terminal.failedCount > 0 {
                    Text("失敗：\(terminal.failedCount)")
                }
            } label: {
                Image(systemName: onlyFailed ? "exclamationmark.triangle.fill" : "ellipsis.circle")
            }
            .accessibilityLabel("終端選項")
        }
    }
}

/// `sheet(item:)` needs an Identifiable wrapper around the selected run id.
private struct TerminalRunID: Identifiable {
    let id: String
}

// MARK: - Row

private struct TerminalRunRow: View {
    let run: TerminalRun

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(run.promptLine)
                    .font(Typo.mono)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if run.isRunning {
                    StatusChip(text: "執行中", kind: .running)
                } else if let code = run.exitCode {
                    StatusChip(text: code == 0 ? "成功" : "失敗 \(code)", kind: code == 0 ? .defaultChip : .danger)
                }
            }

            if !run.stdout.isEmpty {
                Text(run.stdout)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(3)
            }
            if !run.stderr.isEmpty {
                Text(run.stderr)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.badgeRed)
                    .lineLimit(2)
            }

            if let duration = run.durationLabel {
                Text(duration)
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Detail

private struct TerminalRunScreen: View {
    let runID: String
    let terminal: TerminalOutputStore

    @Environment(\.dismiss) private var dismiss

    private var run: TerminalRun? { terminal.runs.first { $0.id == runID } }

    var body: some View {
        ScrollView {
            if let run {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("指令")
                                .sectionLabel()
                            Text(run.promptLine)
                                .font(Typo.mono)
                                .foregroundStyle(Palette.textPrimary)
                                .textSelection(.enabled)
                        }
                    }

                    if !run.stdout.isEmpty {
                        stream(title: "標準輸出", text: run.stdout, tint: Palette.textPrimary)
                    }
                    if !run.stderr.isEmpty {
                        stream(title: "標準錯誤", text: run.stderr, tint: Palette.badgeRed)
                    }
                    if !run.hasOutput {
                        Text("這個指令沒有輸出。")
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textTertiary)
                    }

                    SurfaceCard {
                        VStack(alignment: .leading, spacing: 6) {
                            if let code = run.exitCode {
                                KeyValueRow(key: "結束代碼", value: String(code), mono: true, tint: code == 0 ? Palette.textPrimary : Palette.badgeRed)
                            }
                            if let duration = run.durationLabel {
                                KeyValueRow(key: "花費時間", value: duration)
                            }
                            KeyValueRow(key: "狀態", value: run.isRunning ? "執行中" : "已結束")
                        }
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space4)
            } else {
                EmptyStateView(
                    systemImage: "terminal",
                    title: "找不到這筆輸出",
                    message: "它可能已經不在目前的對話裡。"
                )
            }
        }
        .navigationTitle("指令輸出")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { dismiss() }
            }
        }
    }

    private func stream(title: String, text: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .sectionLabel()
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(Typo.monoSmall)
                    .foregroundStyle(tint)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(Palette.sunken)
            }
        }
    }
}
