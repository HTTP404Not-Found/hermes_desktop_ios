import SwiftUI

/// The scheduled jobs.
///
/// The desktop keeps this in a narrow column with a kebab menu per row; a
/// phone gives it the whole screen, so the row's three marks — the status
/// chip, the schedule and the next run — have to survive the move, and what
/// the kebab did becomes swipe actions and the long-press menu.
struct RoutinesListView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = RoutinesStore()
    @State private var query = ""
    @State private var filter: AutoRoutineGroup?
    @State private var editorTarget: RoutineEditorTarget?
    @State private var showsBlueprints = false
    @State private var deleteTarget: AutoRoutine?
    @State private var notice: String?

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                filterBar
                content
            }
        }
        .navigationTitle("例程")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋例程")
        .refreshable { await store.load() }
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .toolbar { toolbar }
        .sheet(item: $editorTarget) { target in
            RoutineEditorView(target: target, store: store)
        }
        .sheet(isPresented: $showsBlueprints) {
            BlueprintGalleryView(store: store) { blueprint in
                showsBlueprints = false
                editorTarget = .blueprint(blueprint)
            }
        }
        .confirmationDialog(
            "刪除這個例程？",
            isPresented: deleteBinding,
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) { commitDelete() }
            Button("取消", role: .cancel) { deleteTarget = nil }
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
        AutoPlaceholder(
            isLoading: store.isLoading,
            isEmpty: filteredRoutines.isEmpty,
            errorMessage: store.errorMessage,
            emptySystemImage: "clock.arrow.circlepath",
            emptyTitle: query.isEmpty ? "尚無例程" : "找不到符合的例程",
            emptyMessage: query.isEmpty
                ? "建立一個例程，讓代理在排定的時間自己工作。"
                : "試試其他關鍵字，或清除搜尋條件。",
            onRetry: { Task { await store.load() } }
        ) {
            routineList
        }
    }

    private var routineList: some View {
        List {
            ForEach(AutoRoutineGroup.allCases) { group in
                let items = routines(in: group)
                if !items.isEmpty {
                    Section {
                        ForEach(items) { routine in
                            row(routine)
                        }
                    } header: {
                        Text(group.title)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                            .textCase(.uppercase)
                            .tracking(0.6)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }

    private func row(_ routine: AutoRoutine) -> some View {
        NavigationLink {
            RoutineDetailView(routineID: routine.id)
        } label: {
            RoutineRowView(routine: routine, accent: accent)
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
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteTarget = routine
            } label: {
                Label("刪除", systemImage: "trash")
            }

            Button {
                Task { await store.trigger(routine) }
            } label: {
                Label("立即執行", systemImage: "play.fill")
            }
            .tint(accent)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if routine.enabled && !routine.isSpent {
                Button {
                    Task { await store.pause(routine) }
                } label: {
                    Label("暫停", systemImage: "pause.fill")
                }
                .tint(Palette.warning)
            } else if !routine.isSpent {
                Button {
                    Task { await store.resume(routine) }
                } label: {
                    Label("恢復", systemImage: "play.fill")
                }
                .tint(accent)
            }
        }
        .contextMenu {
            Button {
                editorTarget = .edit(routine)
            } label: {
                Label("編輯", systemImage: "pencil")
            }

            Button {
                Task { await store.trigger(routine) }
            } label: {
                Label("立即執行", systemImage: "play.fill")
            }

            if routine.enabled && !routine.isSpent {
                Button {
                    Task { await store.pause(routine) }
                } label: {
                    Label("暫停", systemImage: "pause.fill")
                }
            } else if !routine.isSpent {
                Button {
                    Task { await store.resume(routine) }
                } label: {
                    Label("恢復", systemImage: "play.fill")
                }
            }

            Divider()

            Button(role: .destructive) {
                deleteTarget = routine
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    // MARK: - Filter

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                FilterChip(title: "全部", isSelected: filter == nil, accent: accent) {
                    filter = nil
                }
                ForEach(AutoRoutineGroup.allCases) { group in
                    let count = routines(in: group).count
                    FilterChip(
                        title: count > 0 ? "\(group.title) \(count)" : group.title,
                        isSelected: filter == group,
                        accent: accent
                    ) {
                        filter = filter == group ? nil : group
                    }
                }
            }
            .padding(.horizontal, Metrics.space4)
            .padding(.vertical, Metrics.space2)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showsBlueprints = true
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .accessibilityLabel("從範本建立")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                editorTarget = .new
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("新增例程")
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.space4)
                .padding(.top, Metrics.space2)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Data

    private var filteredRoutines: [AutoRoutine] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = trimmed.isEmpty
            ? store.routines
            : store.routines.filter { routine in
                let haystack = [
                    routine.name,
                    routine.prompt,
                    routine.scheduleDisplay,
                    routine.scheduleExpression,
                    routine.deliver ?? "",
                ].joined(separator: " ").lowercased()
                return haystack.contains(trimmed)
            }
        guard let filter else { return matched.sorted { $0.name < $1.name } }
        return matched.filter { $0.group == filter }.sorted { $0.name < $1.name }
    }

    private func routines(in group: AutoRoutineGroup) -> [AutoRoutine] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.routines
            .filter { $0.group == group }
            .filter { routine in
                guard !trimmed.isEmpty else { return true }
                let haystack = [
                    routine.name,
                    routine.prompt,
                    routine.scheduleDisplay,
                    routine.scheduleExpression,
                ].joined(separator: " ").lowercased()
                return haystack.contains(trimmed)
            }
            .sorted { $0.name < $1.name }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )
    }

    private func commitDelete() {
        guard let routine = deleteTarget else { return }
        deleteTarget = nil
        Task { await store.delete(routine) }
    }

    /// Shows the outcome of an action for a moment, then lets it go.
    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }
}

// MARK: - Row

/// One routine in the list: its status, its schedule and when it runs next.
struct RoutineRowView: View {
    var routine: AutoRoutine
    var accent: Color = Primitive.blue

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(
                color: tint,
                isPulsing: routine.status == .running
            )
            .padding(.top, 7)
            .accessibilityLabel(routine.statusLabel)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(routine.name)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    StatusChip(text: routine.statusLabel, kind: routine.statusChipKind)

                    Spacer(minLength: 4)

                    Text(AutoClock.age(for: routine.nextRunAt))
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                Text(routine.scheduleDisplay)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)

                if let issue = routine.issueLabel {
                    Text(issue)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.danger)
                        .lineLimit(2)
                } else if !routine.prompt.isEmpty {
                    Text(routine.prompt)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    TagPill(text: routine.deliveryLabel, systemImage: "paperplane")
                    if routine.failureStreak > 0 {
                        TagPill(
                            text: "連續失敗 \(routine.failureStreak) 次",
                            systemImage: "exclamationmark.triangle",
                            tint: Palette.danger
                        )
                    }
                    if let profile = routine.profile, !profile.isEmpty {
                        TagPill(text: profile, systemImage: "person")
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var tint: Color {
        switch routine.status {
        case .running: return Primitive.blue
        case .failed: return Palette.danger
        case .notDelivered, .overdue: return Palette.warning
        case .paused: return Palette.textQuaternary
        case .finished: return Palette.textTertiary
        case .scheduled: return Primitive.greenDeep
        }
    }
}

// MARK: - Editor target

/// What the editor sheet is opened for.
enum RoutineEditorTarget: Identifiable {
    case new
    case edit(AutoRoutine)
    case blueprint(AutoBlueprint)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let routine): return "edit-\(routine.id)"
        case .blueprint(let blueprint): return "blueprint-\(blueprint.key)"
        }
    }
}

// MARK: - Template gallery

/// The routine templates the gateway serves.
///
/// A template is a filled-in recipe; picking one opens the editor with its
/// defaults already in place, so the user can adjust before it is saved.
struct BlueprintGalleryView: View {
    let store: RoutinesStore
    var onPick: (AutoBlueprint) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoadingBlueprints {
                    ProgressView("正在載入範本…")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if store.blueprints.isEmpty {
                    EmptyStateView(
                        systemImage: "square.grid.2x2",
                        title: "尚無可用範本",
                        message: "這個閘道版本沒有提供例程範本，或載入範本時發生錯誤。"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(store.blueprints) { blueprint in
                            Button {
                                onPick(blueprint)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(blueprint.title)
                                            .font(Typo.body.weight(.semibold))
                                            .foregroundStyle(Palette.textPrimary)
                                        if !blueprint.category.isEmpty {
                                            TagPill(text: blueprint.category)
                                        }
                                    }
                                    if !blueprint.details.isEmpty {
                                        Text(blueprint.details)
                                            .font(Typo.meta)
                                            .foregroundStyle(Palette.textSecondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    if !blueprint.tags.isEmpty {
                                        HStack(spacing: 6) {
                                            ForEach(blueprint.tags.prefix(4), id: \.self) { tag in
                                                TagPill(text: tag)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("範本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
        }
    }
}
