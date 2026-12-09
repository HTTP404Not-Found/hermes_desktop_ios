import SwiftUI
import UIKit

/// The control panel.
///
/// The desktop's command centre is one overlay with four tabs; a phone keeps
/// the same four panels behind a segmented control, because the panels are
/// about different jobs — what the agent is doing, whether the gateway is
/// healthy, what the tokens cost, and the maintenance the machine needs.
struct CommandCenterView: View {

    enum Section: String, CaseIterable, Identifiable {
        case sessions
        case system
        case usage
        case maintenance

        var id: String { rawValue }

        var title: String {
            switch self {
            case .sessions: return "對話"
            case .system: return "系統"
            case .usage: return "用量"
            case .maintenance: return "維護"
            }
        }

        var systemImage: String {
            switch self {
            case .sessions: return "bubble.left.and.bubble.right"
            case .system: return "waveform.path.ecg"
            case .usage: return "chart.bar"
            case .maintenance: return "wrench.and.screwdriver"
            }
        }
    }

    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var hermes
    @Environment(AppRouter.self) private var router

    @State private var store = CommandCenterStore()
    @State private var section: Section = .sessions
    @State private var query = ""
    @State private var notice: String?
    @State private var showsRestartConfirm = false
    @State private var showsDebugShareConfirm = false
    @State private var resetTarget: String?

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                picker
                panel
            }
        }
        .navigationTitle("指令中心")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.configure(with: settings)
            await load(section)
        }
        .onChange(of: section) { _, newValue in
            Task { await load(newValue) }
        }
        .refreshable { await load(section) }
        .confirmationDialog(
            "重新啟動閘道？",
            isPresented: $showsRestartConfirm,
            titleVisibility: .visible
        ) {
            Button("重新啟動", role: .destructive) { Task { await store.restartGateway() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("閘道會短暫離線，正在進行的對話會中斷。")
        }
        .confirmationDialog(
            "清除記憶檔案？",
            isPresented: resetBinding,
            titleVisibility: .visible
        ) {
            Button("清除", role: .destructive) { commitReset() }
            Button("取消", role: .cancel) { resetTarget = nil }
        } message: {
            Text("被刪除的記憶無法復原。")
        }
        .alert(
            "要將偵錯報告上傳到公開貼上服務嗎？",
            isPresented: $showsDebugShareConfirm
        ) {
            Button("上傳", role: .destructive) {
                Task { await store.shareDebug() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            // The desktop's own copy for the consent dialog
            // (apps/desktop/src/i18n/zh-hant_command_center.ts).
            Text("將摘要上傳到公開貼上服務：Hermes、Python 與作業系統版本，已連線平台與工具集名稱，設定鍵名（不含值），以及警告/錯誤計數。不包含任何日誌行或訊息文字。貼上內容會在 6 小時後自動刪除；若 paste.rs 無法連線，備援的 dpaste.com 會將其公開保留 1 天，且無法提前刪除。")
        }
        .overlay(alignment: .top) { noticeBanner }
        .onChange(of: store.notice) { _, value in
            guard let value else { return }
            store.clearNotice()
            flash(value)
        }
    }

    // MARK: - Chrome

    private var picker: some View {
        Picker("分頁", selection: $section) {
            ForEach(Section.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.space2)
        .background(Palette.stage)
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

    // MARK: - Panels

    @ViewBuilder
    private var panel: some View {
        switch section {
        case .sessions: sessionsPanel
        case .system: systemPanel
        case .usage: usagePanel
        case .maintenance: maintenancePanel
        }
    }

    // MARK: Sessions

    private var sessionsPanel: some View {
        VStack(spacing: 0) {
            SearchField(text: $query, placeholder: "搜尋對話")
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space2)

            AutoPlaceholder(
                isLoading: store.isLoadingSessions,
                isEmpty: filteredSessions.isEmpty,
                errorMessage: store.errorMessage,
                emptySystemImage: "bubble.left.and.bubble.right",
                emptyTitle: query.isEmpty ? "沒有進行中的對話" : "找不到符合的對話",
                emptyMessage: query.isEmpty
                    ? "閘道目前沒有對話紀錄。"
                    : "試試其他關鍵字。",
                onRetry: { Task { await store.loadSessions() } }
            ) {
                List(filteredSessions) { session in
                    Button {
                        Task {
                            await hermes.openSession(session)
                            router.selectedTab = .chat
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(session.displayTitle)
                                    .font(Typo.body.weight(.semibold))
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                if session.isActive == true {
                                    StatusChip(text: "執行中", kind: .running)
                                }
                                Spacer(minLength: 4)
                                Text(AutoClock.age(for: session.lastActive ?? session.startedAt))
                                    .font(Typo.micro)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            Text(session.subtitle)
                                .font(Typo.meta)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                        }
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
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var filteredSessions: [SessionInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = store.sessions.sorted {
            ($0.lastActive ?? $0.startedAt ?? .distantPast) > ($1.lastActive ?? $1.startedAt ?? .distantPast)
        }
        guard !trimmed.isEmpty else { return sorted }
        return sorted.filter {
            $0.displayTitle.lowercased().contains(trimmed) || $0.id.lowercased().contains(trimmed)
        }
    }

    // MARK: System

    private var systemPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                statusCard
                if let action = store.actionStatus {
                    actionCard(action)
                }
                logsCard
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space8)
        }
    }

    private var statusCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(title: "閘道", subtitle: nil) {
                    if store.isLoadingSystem {
                        ProgressView().controlSize(.small)
                    }
                }

                if let status = store.status {
                    HStack(spacing: 8) {
                        StatusDot(
                            color: status.gatewayRunning == true ? Primitive.greenDeep : Palette.warning,
                            isPulsing: status.gatewayRunning == true
                        )
                        Text(status.gatewayRunning == true ? "閘道執行中" : "閘道沒有執行")
                            .font(Typo.body.weight(.semibold))
                            .foregroundStyle(Palette.textPrimary)
                    }
                    AutoFactRow(key: "版本", value: status.version ?? "—")
                    AutoFactRow(key: "作用中的對話", value: "\(status.activeSessions ?? 0)")
                    if let state = status.gatewayState, !state.isEmpty {
                        AutoFactRow(key: "閘道狀態", value: state)
                    }
                    if let home = status.hermesHome, !home.isEmpty {
                        AutoFactRow(key: "Hermes 目錄", value: home, mono: true)
                    }
                } else if store.isLoadingSystem {
                    Text("正在讀取狀態…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    Text("閘道沒有回報狀態。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }

                Divider().padding(.vertical, 2)

                SecondaryButton(
                    title: "重新啟動閘道",
                    systemImage: "arrow.clockwise",
                    action: { showsRestartConfirm = true }
                )

                Button {
                    Task { await store.checkUpdate() }
                } label: {
                    HStack {
                        Text("檢查更新")
                        Spacer()
                        if let check = store.updateCheck {
                            Text(check.updateAvailable ? "有新版本" : "已是最新")
                                .font(Typo.meta)
                                .foregroundStyle(
                                    check.updateAvailable ? Primitive.blue : Palette.textTertiary
                                )
                        }
                    }
                    .font(Typo.ui).fontWeight(.medium)
                    .foregroundStyle(Primitive.blue)
                }
                .buttonStyle(.plain)

                if let check = store.updateCheck, check.updateAvailable {
                    InlineBanner(
                        kind: .info,
                        title: "可更新到 \(check.sourceVersion ?? check.currentVersion)",
                        message: check.message ?? check.installMethod
                    )
                }
            }
        }
    }

    private func actionCard(_ action: AutoActionStatus) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(title: action.name, subtitle: nil) {
                    StatusChip(
                        text: action.running ? "執行中" : "已結束",
                        kind: action.running ? .running : .defaultChip
                    )
                }
                if action.lines.isEmpty {
                    Text("沒有輸出。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    CodeBlock(code: action.lines.joined(separator: "\n"), language: nil)
                }
            }
        }
    }

    private var logsCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("記錄", subtitle: "最近 200 行")
                if store.logs.isEmpty {
                    Text("閘道沒有輸出記錄。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    CodeBlock(code: store.logs.joined(separator: "\n"), language: nil)
                }
            }
        }
    }

    // MARK: Usage

    private var usagePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                usagePicker
                if let usage = store.usage {
                    usageTotals(usage)
                    usageModels(usage)
                    usageDaily(usage)
                } else if store.isLoadingUsage {
                    ProgressView("正在讀取用量…")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                } else {
                    InlineBanner(
                        kind: .error,
                        title: "讀取不到用量",
                        message: store.errorMessage
                    )
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space8)
        }
    }

    private var usagePicker: some View {
        Picker("期間", selection: Binding(
            get: { store.usageDays },
            set: { newValue in Task { await store.loadUsage(days: newValue) } }
        )) {
            Text("7 天").tag(7)
            Text("30 天").tag(30)
            Text("90 天").tag(90)
        }
        .pickerStyle(.segmented)
    }

    private func usageTotals(_ usage: AutoUsage) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("總計", subtitle: "最近 \(usage.periodDays) 天")
                AutoFactRow(key: "輸入 token", value: AutoFormat.tokens(usage.totals.inputTokens))
                AutoFactRow(key: "輸出 token", value: AutoFormat.tokens(usage.totals.outputTokens))
                AutoFactRow(key: "推理 token", value: AutoFormat.tokens(usage.totals.reasoningTokens))
                AutoFactRow(key: "快取讀取", value: AutoFormat.tokens(usage.totals.cacheReadTokens))
                AutoFactRow(key: "API 呼叫", value: "\(usage.totals.apiCalls)")
                AutoFactRow(key: "對話數", value: "\(usage.totals.sessions)")
                AutoFactRow(
                    key: "花費",
                    value: AutoFormat.cost(usage.totals.actualCost > 0 ? usage.totals.actualCost : usage.totals.estimatedCost)
                )
            }
        }
    }

    private func usageModels(_ usage: AutoUsage) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("依模型")
                if usage.byModel.isEmpty {
                    Text("這段期間沒有用量紀錄。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    ForEach(usage.byModel) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(entry.model.isEmpty ? entry.provider : entry.model)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer()
                                Text(AutoFormat.cost(entry.cost))
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            usageBar(entry)
                            Text(
                                "輸入 \(AutoFormat.tokens(entry.inputTokens)) · "
                                + "輸出 \(AutoFormat.tokens(entry.outputTokens)) · "
                                + "呼叫 \(entry.apiCalls) 次"
                            )
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func usageDaily(_ usage: AutoUsage) -> some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("依日")
                if usage.daily.isEmpty {
                    Text("沒有每日紀錄。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    let largest = max(1, usage.daily.map { $0.inputTokens + $0.outputTokens }.max() ?? 1)
                    ForEach(usage.daily) { day in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(day.day)
                                    .font(Typo.monoSmall)
                                    .foregroundStyle(Palette.textSecondary)
                                Spacer()
                                Text(AutoFormat.tokens(day.inputTokens + day.outputTokens))
                                    .font(Typo.micro)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Palette.sunken)
                                        .frame(height: 6)
                                    Capsule()
                                        .fill(Primitive.blue.opacity(0.75))
                                        .frame(
                                            width: geometry.size.width
                                                * CGFloat(day.inputTokens + day.outputTokens)
                                                / CGFloat(largest),
                                            height: 6
                                        )
                                }
                            }
                            .frame(height: 6)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
    }

    private func usageBar(_ entry: AutoUsageModel) -> some View {
        GeometryReader { geometry in
            let total = max(1, entry.inputTokens + entry.outputTokens)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.sunken)
                    .frame(height: 6)
                HStack(spacing: 2) {
                    Capsule()
                        .fill(Primitive.blue.opacity(0.8))
                        .frame(
                            width: max(0, geometry.size.width - 2)
                                * CGFloat(entry.inputTokens) / CGFloat(total),
                            height: 6
                        )
                    Capsule()
                        .fill(Primitive.violet.opacity(0.8))
                        .frame(
                            width: max(0, geometry.size.width - 2)
                                * CGFloat(entry.outputTokens) / CGFloat(total),
                            height: 6
                        )
                }
            }
        }
        .frame(height: 6)
    }

    // MARK: Maintenance

    private var maintenancePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                operationsCard
                curatorCard
                memoryCard
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space8)
        }
    }

    private var operationsCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("執行維護")

                maintenanceRow(
                    title: "診斷",
                    subtitle: "檢查設定與環境是否正確",
                    action: { await store.runDoctor() }
                )
                maintenanceRow(
                    title: "安全稽核",
                    subtitle: "檢查金鑰與權限設定",
                    action: { await store.runSecurityAudit() }
                )
                maintenanceRow(
                    title: "備份",
                    subtitle: "把目前的設定打包成壓縮檔",
                    action: { await store.runBackup() }
                )
                maintenanceRow(
                    title: store.isSharingDebug ? "上傳中" : "分享診斷資料",
                    subtitle: "上傳版本、設定鍵名與錯誤計數（不含日誌內容），取得可分享的連結",
                    isDisabled: store.isSharingDebug,
                    action: { showsDebugShareConfirm = true }
                )

                if let share = store.debugShare, !(share.urls ?? [:]).isEmpty {
                    debugShareLinks(share)
                }
                if let error = store.debugShareError {
                    Text(error)
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }

    /// The links the diagnostics upload came back with, each one copyable.
    private func debugShareLinks(_ share: DebugShareResponse) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text("分享連結")
                .font(Typo.micro)
                .foregroundStyle(Palette.textSecondary)
            ForEach((share.urls ?? [:]).sorted(by: { $0.key < $1.key }), id: \.key) { entry in
                HStack {
                    Text("\(entry.key): \(entry.value)")
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("複製") {
                        UIPasteboard.general.string = entry.value
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if let seconds = share.autoDeleteSeconds, seconds > 0 {
                Text("貼上內容會在 \(seconds / 3600) 小時後自動刪除。")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .padding(Metrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.fill8)
        }
    }

    private func maintenanceRow(
        title: String,
        subtitle: String,
        isDisabled: Bool = false,
        action: @escaping () async -> Void
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(subtitle)
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
            Spacer()
            Button(title) {
                Task { await action() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isLoadingMaintenance || isDisabled)
        }
        .padding(.vertical, 2)
    }

    private var curatorCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(title: "整理工具", subtitle: nil) {
                    if store.curator == nil {
                        ProgressView().controlSize(.small)
                    } else if store.curator?.enabled == true {
                        StatusChip(
                            text: store.curator?.paused == true ? "已暫停" : "執行中",
                            kind: store.curator?.paused == true ? .warning : .running
                        )
                    } else {
                        StatusChip(text: "未啟用", kind: .empty)
                    }
                }

                if let curator = store.curator {
                    AutoFactRow(key: "上次執行", value: AutoClock.stamp(curator.lastRunAt))
                    if let interval = curator.intervalHours {
                        AutoFactRow(key: "間隔", value: "\(interval) 小時")
                    }
                }

                HStack(spacing: Metrics.space2) {
                    if store.curator?.enabled == true {
                        SecondaryButton(
                            title: store.curator?.paused == true ? "恢復" : "暫停",
                            systemImage: store.curator?.paused == true ? "play.fill" : "pause.fill",
                            action: { Task { await store.setCuratorPaused(!(store.curator?.paused ?? false)) } }
                        )
                    }
                    SecondaryButton(
                        title: "立即執行",
                        systemImage: "bolt.fill",
                        action: { Task { await store.runCurator() } }
                    )
                }
            }
        }
    }

    private var memoryCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("記憶資料")

                if let memory = store.memory {
                    AutoFactRow(key: "來源", value: memory.active ?? "內建")
                    let files = memory.builtinFiles ?? [:]
                    ForEach(files.keys.sorted(), id: \.self) { key in
                        AutoFactRow(
                            key: key,
                            value: AutoFormat.bytes(files[key] ?? 0)
                        )
                    }
                } else {
                    Text("閘道沒有回報記憶狀態。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }

                Button(role: .destructive) {
                    resetTarget = "memory"
                } label: {
                    Text("清除記憶檔案")
                        .font(Typo.ui)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Actions

    private func load(_ section: Section) async {
        switch section {
        case .sessions:
            await store.loadSessions()
        case .system:
            await store.loadSystem()
        case .usage:
            await store.loadUsage()
        case .maintenance:
            await store.loadMaintenance()
        }
    }

    private var resetBinding: Binding<Bool> {
        Binding(
            get: { resetTarget != nil },
            set: { if !$0 { resetTarget = nil } }
        )
    }

    private func commitReset() {
        guard let target = resetTarget else { return }
        resetTarget = nil
        Task { await store.resetMemory(target: target) }
    }
}
