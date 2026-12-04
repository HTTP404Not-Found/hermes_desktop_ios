import SwiftUI

/// One routine in full.
///
/// The desktop's detail pane is a wall of facts; a phone keeps the same facts
/// but stacks them into cards the thumb can scroll, with the actions that
/// matter most pinned to the bottom.
struct RoutineDetailView: View {

    let routineID: String

    @Environment(AppSettings.self) private var settings
    @State private var store = RoutineDetailStore()
    @State private var showsDeleteConfirm = false
    @State private var deleted = false
    @State private var notice: String?

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            if deleted {
                EmptyStateView(
                    systemImage: "trash",
                    title: "已刪除",
                    message: "這個例程已從閘道移除。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
            }
        }
        .navigationTitle(store.routine?.name ?? "例程")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task {
            await store.configure(with: settings)
            await store.load(id: routineID)
        }
        .refreshable { await store.load(id: routineID) }
        .confirmationDialog(
            "刪除這個例程？",
            isPresented: $showsDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) { commitDelete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("刪除後排程也會一併移除，已經產生的執行紀錄不受影響。")
        }
        .overlay(alignment: .top) { noticeBanner }
        .onChange(of: store.notice) { _, value in
            guard let value else { return }
            store.clearNotice()
            flash(value)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.routine == nil {
            ProgressView("正在載入…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = store.errorMessage, store.routine == nil {
            VStack(spacing: 14) {
                InlineBanner(kind: .error, title: "讀取失敗", message: error)
                SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise") {
                    Task { await store.load(id: routineID) }
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let routine = store.routine {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    statusCard(routine)
                    scheduleCard(routine)
                    promptCard(routine)
                    deliveryCard(routine)
                    behaviourCard(routine)
                    executionCard(routine)
                    if let error = store.errorMessage {
                        InlineBanner(kind: .error, title: "發生錯誤", message: error)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, Metrics.space8)
            }
            .safeAreaInset(edge: .bottom) { actionBar(routine) }
        }
    }

    // MARK: - Cards

    private func statusCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(title: "狀態", subtitle: nil) {
                    StatusChip(text: routine.statusLabel, kind: routine.statusChipKind)
                }
                AutoFactRow(key: "名稱", value: routine.name)
                AutoFactRow(key: "排程", value: routine.scheduleDisplay)
                if !routine.scheduleExpression.isEmpty {
                    AutoFactRow(key: "排程表達式", value: routine.scheduleExpression, mono: true)
                }
                AutoFactRow(key: "下次執行", value: AutoClock.stamp(routine.nextRunAt))
                AutoFactRow(key: "上次執行", value: AutoClock.stamp(routine.lastRunAt))
                AutoFactRow(key: "連續失敗", value: "\(routine.failureStreak) 次")
                if let issue = routine.issueLabel {
                    InlineBanner(kind: .warning, title: "需要處理", message: issue)
                }
            }
        }
    }

    private func scheduleCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("排程")
                if let kind = routine.scheduleKind, !kind.isEmpty {
                    AutoFactRow(key: "類型", value: kind)
                }
                if let times = routine.repeatTimes, times > 0 {
                    AutoFactRow(
                        key: "執行次數",
                        value: "\(routine.repeatCompleted ?? 0) / \(times)"
                    )
                }
                AutoFactRow(key: "補跑", value: routine.catchUp == true ? "開啟" : "關閉")
                if !routine.contextFrom.isEmpty {
                    AutoFactRow(key: "沿用上文", value: routine.contextFrom.joined(separator: "、"))
                }
                if let profile = routine.profile, !profile.isEmpty {
                    AutoFactRow(key: "代理", value: profile)
                }
            }
        }
    }

    private func promptCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("指示")
                if routine.prompt.isEmpty {
                    Text("（沒有指令）")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    Text(routine.prompt)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !routine.skills.isEmpty {
                    Divider().padding(.vertical, 2)
                    SectionHeader("技能")
                    FlowTags(tags: routine.skills)
                }
                if let script = routine.script, !script.isEmpty {
                    Divider().padding(.vertical, 2)
                    SectionHeader("腳本")
                    CodeBlock(code: script, language: "sh")
                }
                if routine.noAgent {
                    Divider().padding(.vertical, 2)
                    TagPill(text: "只跑腳本，不呼叫代理", systemImage: "bolt.slash", tint: Palette.warning)
                }
            }
        }
    }

    private func deliveryCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("結果去向")
                AutoFactRow(key: "目的地", value: routine.deliveryLabel)
                if let model = routine.model, !model.isEmpty {
                    AutoFactRow(key: "模型", value: model)
                }
                if let provider = routine.provider, !provider.isEmpty {
                    AutoFactRow(key: "供應商", value: provider)
                }
            }
        }
    }

    private func behaviourCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("最近一次執行")
                AutoFactRow(key: "結果", value: routine.lastStatus ?? "—")
                if let error = routine.lastError, !error.isEmpty {
                    InlineBanner(kind: .error, title: "錯誤", message: error)
                }
                if let error = routine.lastDeliveryError, !error.isEmpty {
                    InlineBanner(kind: .warning, title: "未送達", message: error)
                }
                if routine.lastRunSilent {
                    TagPill(text: "這次執行沒有產生新結果", systemImage: "speaker.slash")
                }
            }
        }
    }

    private func executionCard(_ routine: AutoRoutine) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("執行紀錄")
                if let execution = routine.execution {
                    AutoFactRow(key: "嘗試", value: execution.id.isEmpty ? "—" : execution.id, mono: true)
                    AutoFactRow(key: "狀態", value: execution.status ?? "—")
                    AutoFactRow(key: "送達結果", value: execution.deliveryOutcome ?? "—")
                    AutoFactRow(key: "開始時間", value: AutoClock.stamp(execution.claimedAt))
                    if let error = execution.error, !error.isEmpty {
                        InlineBanner(kind: .error, title: "錯誤", message: error)
                    }
                } else {
                    Text("閘道沒有回報這次嘗試的細節。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
                NavigationLink {
                    RoutineRunsView(routineID: routine.id, routineName: routine.name)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.bullet.rectangle")
                        Text("查看全部執行紀錄")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .font(Typo.ui).fontWeight(.medium)
                    .foregroundStyle(Primitive.blue)
                    .padding(.top, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Actions

    private func actionBar(_ routine: AutoRoutine) -> some View {
        VStack(spacing: Metrics.space2) {
            HStack(spacing: Metrics.space2) {
                if routine.enabled && !routine.isSpent {
                    SecondaryButton(
                        title: "暫停",
                        systemImage: "pause.fill",
                        action: { Task { await store.pause() } }
                    )
                } else if !routine.isSpent {
                    SecondaryButton(
                        title: "恢復",
                        systemImage: "play.fill",
                        action: { Task { await store.resume() } }
                    )
                }

                PrimaryButton(
                    title: store.isBusy ? "處理中" : "立即執行",
                    systemImage: "bolt.fill",
                    isLoading: store.isBusy,
                    action: { Task { await store.trigger() } }
                )
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space2)
        .padding(.bottom, Metrics.space2)
        .background {
            Rectangle()
                .fill(Palette.stage)
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.08), radius: 8, y: -2)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    Task { await store.cancel() }
                } label: {
                    Label("停止這次執行", systemImage: "stop.circle")
                }
                .disabled(!isRunning)

                Button {
                    Task { await store.trigger() }
                } label: {
                    Label("立即執行", systemImage: "bolt.fill")
                }

                Divider()

                Button(role: .destructive) {
                    showsDeleteConfirm = true
                } label: {
                    Label("刪除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }
    }

    private var isRunning: Bool {
        store.routine?.status == .running
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.space2)
        }
    }

    /// Shows the outcome of an action for a moment, then lets it go.
    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }

    private func commitDelete() {
        Task {
            if await store.delete() {
                deleted = true
            }
        }
    }
}

// MARK: - Tag row

/// A row of tags that wraps when the list is long.
struct FlowTags: View {
    var tags: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(tags.prefix(8), id: \.self) { tag in
                TagPill(text: tag)
            }
        }
    }
}
