import SwiftUI

/// The installed plugins.
///
/// The desktop's plugin tab lists every plugin with its own switch; a phone
/// keeps the switch on the row and moves the rest of the verbs into the
/// swipe actions and the long-press menu.
struct PluginsView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = PluginStore()
    @State private var query = ""
    @State private var removeTarget: PluginRow?
    @State private var showUpdateResults = false

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("外掛")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋外掛")
        .toolbar { toolbar }
        .task { await store.load(settings) }
        .refreshable { await store.load(settings) }
        .confirmationDialog(
            "移除這個外掛？",
            isPresented: removeBinding,
            titleVisibility: .visible
        ) {
            Button("移除", role: .destructive) {
                guard let plugin = removeTarget else { return }
                removeTarget = nil
                Task { await store.remove(plugin) }
            }
            Button("取消", role: .cancel) { removeTarget = nil }
        } message: {
            Text("外掛的檔案會從這台機器上刪除，之後可以從技能市集重新安裝。")
        }
        .sheet(isPresented: $showUpdateResults) {
            PluginUpdateResultsSheet(results: store.updateResults, skipped: store.skipped)
        }
        .overlay(alignment: .top) { noticeBanner }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.plugins.isEmpty {
            ProgressView("正在載入外掛…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = store.errorMessage, store.plugins.isEmpty {
            VStack(spacing: Metrics.space4) {
                InlineBanner(kind: .error, title: "讀不到外掛清單", message: error)
                SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise") {
                    Task { await store.load(settings) }
                }
                .padding(.horizontal, Metrics.gutter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            emptyState
        } else {
            pluginList
        }
    }

    private var pluginList: some View {
        List {
            if !store.updatablePlugins.isEmpty {
                Section {
                    Button {
                        Task {
                            await store.updateAll()
                            showUpdateResults = true
                        }
                    } label: {
                        HStack {
                            Label("更新全部", systemImage: "arrow.down.circle")
                            Spacer()
                            Text("\(store.updatablePlugins.count)")
                                .font(Typo.chip)
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                    .disabled(store.busyKeys.contains("*"))
                } header: {
                    Text("可用更新")
                } footer: {
                    Text("會更新每一個目錄裡有新版的外掛。")
                }
            }

            ForEach(PluginSection.allCases) { section in
                let items = filtered.filter { section.matches($0) }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { plugin in
                            row(plugin)
                        }
                    } header: {
                        Text(section.title)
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

    private func row(_ plugin: PluginRow) -> some View {
        NavigationLink {
            PluginDetailView(pluginName: plugin.name, store: store)
        } label: {
            PluginRowView(plugin: plugin, isBusy: store.busyKeys.contains(plugin.id))
        }
        .buttonStyle(.plain)
        .listRowInsets(
            EdgeInsets(
                top: Metrics.space2,
                leading: Metrics.gutter,
                bottom: Metrics.space2,
                trailing: Metrics.gutter
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                removeTarget = plugin
            } label: {
                Label("移除", systemImage: "trash")
            }
            if plugin.updateAvailable {
                Button {
                    Task { await store.update(plugin) }
                } label: {
                    Label("更新", systemImage: "arrow.down.circle")
                }
                .tint(accent)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                Task { await store.setEnabled(plugin, enabled: !isEnabled(plugin)) }
            } label: {
                Label(isEnabled(plugin) ? "停用" : "啟用", systemImage: "power")
            }
            .tint(accent)
        }
        .contextMenu {
            Button {
                Task { await store.setEnabled(plugin, enabled: !isEnabled(plugin)) }
            } label: {
                Label(isEnabled(plugin) ? "停用" : "啟用", systemImage: "power")
            }
            if plugin.updateAvailable {
                Button {
                    Task { await store.update(plugin) }
                } label: {
                    Label("更新", systemImage: "arrow.down.circle")
                }
            }
            Divider()
            Button(role: .destructive) {
                removeTarget = plugin
            } label: {
                Label("移除", systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        Group {
            if query.isEmpty {
                EmptyStateView(
                    systemImage: "puzzlepiece.extension.fill",
                    title: "尚無外掛",
                    message: "外掛可以替 Hermes 加上新的工具、指令與 MCP 伺服器。到技能市集挑一個安裝。",
                    actionTitle: "檢查更新",
                    action: { Task { await store.check() } }
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到符合的外掛",
                    message: "試試其他關鍵字。",
                    actionTitle: "清除搜尋",
                    action: { query = "" }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    Task { await store.check() }
                } label: {
                    Label("檢查更新", systemImage: "arrow.triangle.2.circlepath")
                }
                Button {
                    Task {
                        await store.updateAll()
                        showUpdateResults = true
                    }
                } label: {
                    Label("更新全部", systemImage: "arrow.down.circle")
                }
                .disabled(store.busyKeys.contains("*"))
                Button {
                    Task { await store.load(settings) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = store.notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.space2)
        }
    }

    // MARK: - Data

    private var filtered: [PluginRow] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.plugins.filter { plugin in
            guard !trimmed.isEmpty else { return true }
            return plugin.displayName.localizedCaseInsensitiveContains(trimmed)
                || plugin.details.localizedCaseInsensitiveContains(trimmed)
                || plugin.catalogName?.localizedCaseInsensitiveContains(trimmed) == true
        }
    }

    private func isEnabled(_ plugin: PluginRow) -> Bool {
        plugin.status != "disabled" && plugin.status != "error" && plugin.status != "failed"
    }

    private var removeBinding: Binding<Bool> {
        Binding(
            get: { removeTarget != nil },
            set: { if !$0 { removeTarget = nil } }
        )
    }
}

// MARK: - Sections

enum PluginSection: String, CaseIterable, Identifiable {
    case needsUpdate
    case enabled
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .needsUpdate: return "可更新"
        case .enabled: return "已啟用"
        case .disabled: return "已停用"
        }
    }

    func matches(_ plugin: PluginRow) -> Bool {
        switch self {
        case .needsUpdate: return plugin.updateAvailable
        case .enabled: return plugin.status != "disabled" && plugin.status != "error" && plugin.status != "failed"
        case .disabled: return plugin.status == "disabled" || plugin.status == "error" || plugin.status == "failed"
        }
    }
}

// MARK: - Row

struct PluginRowView: View {
    var plugin: PluginRow
    var isBusy: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: "puzzlepiece.extension.fill", colors: [plugin.tint, plugin.tint.opacity(0.6)], size: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(plugin.displayName)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    }
                }
                HStack(spacing: 6) {
                    Text(plugin.tierLabel)
                    if !plugin.version.isEmpty {
                        Text("·")
                        Text(plugin.version)
                    }
                    if plugin.updateAvailable {
                        Text("·")
                        Text("可更新").foregroundStyle(Primitive.orangeDeep)
                    }
                }
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            if !plugin.tools.isEmpty {
                TagPill(text: "\(plugin.tools.count) 個工具", tint: Palette.textTertiary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

// MARK: - Update results

/// What the bulk update did, row by row.
struct PluginUpdateResultsSheet: View {
    var results: [PluginUpdateAllRow]
    var skipped: [PluginUpdateAllSkip]

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if results.isEmpty && skipped.isEmpty {
                    EmptyStateView(
                        systemImage: "checkmark.circle",
                        title: "沒有需要更新的外掛",
                        message: "所有外掛都已經是最新版本。"
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Section("結果") {
                        ForEach(results) { row in
                            HStack {
                                Text(row.name)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer()
                                Text(row.statusLabel)
                                    .font(Typo.meta)
                                    .foregroundStyle(tint(for: row.status))
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    if !skipped.isEmpty {
                        Section("略過") {
                            ForEach(skipped) { row in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.name)
                                        .font(Typo.body)
                                        .foregroundStyle(Palette.textPrimary)
                                    if let reason = row.reason {
                                        Text(reason)
                                            .font(Typo.meta)
                                            .foregroundStyle(Palette.textTertiary)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("更新結果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func tint(for status: String) -> Color {
        switch status {
        case "updated": return Palette.badgeGreen
        case "failed": return Palette.badgeRed
        case "needs_review": return Palette.badgeAmber
        default: return Palette.textTertiary
        }
    }
}
