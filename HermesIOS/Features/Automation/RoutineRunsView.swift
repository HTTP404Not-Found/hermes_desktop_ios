import SwiftUI

/// The sessions one routine produced.
///
/// The desktop shows the runs in a table with an outcome chip each; a phone
/// stacks them newest first, and the chip is only shown where the gateway
/// actually says what happened — a run whose outcome it never reported stays
/// unlabelled rather than being guessed at.
struct RoutineRunsView: View {

    let routineID: String
    var routineName: String = "例程"

    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var hermes
    @Environment(AppRouter.self) private var router

    @State private var store = RoutineRunsStore()

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            AutoPlaceholder(
                isLoading: store.isLoading,
                isEmpty: store.runs.isEmpty,
                errorMessage: store.errorMessage,
                emptySystemImage: "list.bullet.rectangle",
                emptyTitle: "尚無執行紀錄",
                emptyMessage: "這個例程還沒有跑過，或閘道沒有保留它的紀錄。",
                onRetry: { Task { await store.load(jobID: routineID) } }
            ) {
                runList
            }
        }
        .navigationTitle(routineName.isEmpty ? "執行紀錄" : "\(routineName) 的紀錄")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.load(jobID: routineID) }
        .task {
            await store.configure(with: settings)
            await store.load(jobID: routineID)
        }
    }

    private var runList: some View {
        List {
            ForEach(store.runs) { run in
                Button {
                    Task {
                        await hermes.openSession(run)
                        router.selectedTab = .chat
                    }
                } label: {
                    RunRowView(run: run)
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

            if store.runs.count >= store.limit {
                Section {
                    Button {
                        Task { await store.loadMore(jobID: routineID) }
                    } label: {
                        HStack {
                            Spacer()
                            if store.isLoading {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("載入更多").font(Typo.ui).fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }
}

// MARK: - Row

/// One run of a routine.
struct RunRowView: View {
    var run: SessionInfo

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(color: tint, isPulsing: isRunning)
                .padding(.top, 7)
                .accessibilityLabel(chip?.label ?? "執行完成")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(run.displayTitle)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    if let chip {
                        StatusChip(text: chip.label, kind: chip.kind)
                    }

                    Spacer(minLength: 4)

                    Text(AutoClock.short(run.endedAt ?? run.lastActive ?? run.startedAt))
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                let preview = (run.preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if preview.isEmpty {
                    Text("（沒有預覽內容）")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    Text(preview)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(3)
                }

                HStack(spacing: 6) {
                    if let duration = duration {
                        TagPill(text: duration, systemImage: "clock")
                    }
                    if let model = run.model, !model.isEmpty {
                        TagPill(text: model)
                    }
                    if let count = run.messageCount, count > 0 {
                        TagPill(text: "\(count) 則訊息", systemImage: "bubble.left")
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var isRunning: Bool {
        run.source == "cron" && run.endedAt == nil && run.schedulerOwned == true
    }

    /// The outcome the gateway itself reported. The backend titles a run it
    /// reports itself as `<狀態> · <原因>`; anything else is a chat's own
    /// title and says nothing about the outcome.
    private var chip: (label: String, kind: StatusChip.Kind)? {
        guard let title = run.title else { return nil }
        guard let separator = title.range(of: " · ") else { return nil }
        let status = String(title[title.startIndex..<separator.lowerBound])
            .trimmingCharacters(in: .whitespaces)
            .uppercased()
        let reason = String(title[separator.upperBound...])

        switch status {
        case "COMPLETED", "OK", "SUCCEEDED":
            return ("成功", .running)
        case "FAILED", "ERROR":
            return ("失敗", .danger)
        case "DELIVERY FAILED":
            return ("未送達", .warning)
        case "MISSED":
            return ("未執行", .warning)
        case "CANCELLED":
            return ("已取消", .empty)
        default:
            return nil
        }
    }

    private var duration: String? {
        guard run.source == "cron", let ended = run.endedAt, let started = run.startedAt else { return nil }
        let seconds = Int(ended.timeIntervalSince(started))
        guard seconds >= 0 else { return nil }
        return AutoFormat.duration(seconds: seconds)
    }

    private var tint: Color {
        switch chip?.kind {
        case .danger: return Palette.danger
        case .warning: return Palette.warning
        case .running: return Primitive.greenDeep
        case .empty: return Palette.textQuaternary
        case .defaultChip: return Primitive.blue
        case nil: return isRunning ? Primitive.blue : Palette.textQuaternary
        }
    }
}
