import SwiftUI

/// The diagnostics screen — the desktop's diagnostics rows and the dashboard's
/// System page.
///
/// What the gateway is doing, what its log says, and the maintenance actions
/// it can run on itself.
struct DiagnosticsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var diagnostics = DiagnosticsStore()

    var body: some View {
        List {
            statusSection
            logsSection
            actionsSection
            if let errorMessage = diagnostics.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let notice = diagnostics.notice {
                Section {
                    InlineBanner(kind: .success, title: notice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("診斷")
        .task {
            await diagnostics.configure(with: settings)
            await diagnostics.loadLogs()
        }
        .refreshable {
            await store.configure(with: settings)
            await diagnostics.loadLogs()
        }
    }

    // MARK: - Status

    private var statusSection: some View {
        Section {
            if let status = store.serverStatus {
                SettingsDetailRow(key: "閘道版本", value: status.version ?? "未知")
                SettingsDetailRow(key: "閘道狀態", value: status.gatewayState ?? "未知")
                if let running = status.gatewayRunning {
                    SettingsDetailRow(key: "閘道程序", value: running ? "執行中" : "未執行")
                }
                if let sessions = status.activeSessions {
                    SettingsDetailRow(key: "進行中的對話", value: "\(sessions)")
                }
                if let configVersion = status.configVersion {
                    SettingsDetailRow(key: "設定版本", value: "\(configVersion)")
                }
                if let home = status.hermesHome {
                    SettingsDetailRow(key: "Hermes 目錄", value: home, mono: true)
                }
            } else {
                Text("尚未讀取閘道狀態。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "閘道狀態")
        }
    }

    // MARK: - Logs

    private var logsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DiagnosticsStore.levels, id: \.self) { level in
                        FilterChip(
                            title: level == "ALL" ? "全部" : level,
                            isSelected: diagnostics.level == level,
                            accent: Primitive.blue
                        ) {
                            Task { await diagnostics.setLevel(level) }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            if diagnostics.logs.isEmpty {
                if diagnostics.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Text("這個閘道還沒有日誌。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            } else {
                ForEach(Array(diagnostics.logs.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            SettingsSectionLabel(
                title: "日誌",
                subtitle: diagnostics.logFile.map { "檔案：\($0)" }
            )
        }
    }

    // MARK: - Maintenance

    private var actionsSection: some View {
        Section {
            ForEach(DiagnosticsStore.maintenanceActions) { action in
                actionRow(action)
            }
        } header: {
            SettingsSectionLabel(title: "維護動作")
        } footer: {
            Text("這些動作由後端在背景執行，輸出會顯示在下面。")
        }
    }

    private func actionRow(_ action: DiagnosticsStore.MaintenanceAction) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await diagnostics.run(action) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: action.systemImage)
                        .font(.system(size: 13))
                        .foregroundStyle(Primitive.blue)
                    Text(action.title)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Spacer()
                    if diagnostics.isWorking {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .buttonStyle(.plain)

            if let status = diagnostics.statuses[action.id] {
                if status.running == true {
                    Text("執行中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else if let exitCode = status.exitCode {
                    Text(exitCode == 0 ? "完成" : "結束（代碼 \(exitCode)）")
                        .font(Typo.meta)
                        .foregroundStyle(exitCode == 0 ? Palette.badgeGreen : Palette.badgeRed)
                }
                if let lines = status.lines, !lines.isEmpty {
                    ForEach(Array(lines.suffix(20).enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
