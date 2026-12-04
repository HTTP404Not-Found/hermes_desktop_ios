import SwiftUI
import UIKit

/// The skills one agent can use.
///
/// The desktop shows them on a shelf next to the marketplace; a phone gets
/// one list, and the marketplace keeps its own screen.
struct SkillsListView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = CapabilitiesStore()
    @State private var query = ""
    @State private var filter: SkillListFilter = .all

    var body: some View {
        content
            .navigationTitle("技能")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋技能")
            .refreshable { await store.load(settings: settings) }
            .task { await store.load(settings: settings) }
            .toolbar { toolbarContent }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.skills.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.skills.isEmpty {
            if let error = store.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法讀取技能",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await store.load(settings: settings) }
                }
            } else {
                EmptyStateView(
                    systemImage: "wand.and.stars",
                    title: "尚無技能",
                    message: "這個代理還沒有可以使用的技能。到「技能市集」看看有什麼可以安裝。"
                )
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let error = store.errorMessage {
                Section {
                    InlineBanner(kind: .warning, title: "部分內容讀取失敗", message: error)
                        .listRowInsets(EdgeInsets(top: 8, leading: Metrics.gutter, bottom: 8, trailing: Metrics.gutter))
                }
            }

            Section {
                filterBar
                    .listRowInsets(EdgeInsets(top: 4, leading: Metrics.gutter, bottom: 4, trailing: Metrics.gutter))
                    .listRowBackground(Color.clear)
            }

            ForEach(groups, id: \.category) { group in
                Section(group.category) {
                    ForEach(group.skills) { skill in
                        NavigationLink {
                            SkillDetailScreen(skill: skill, store: store)
                        } label: {
                            SkillRow(skill: skill)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                Task { await store.setSkillEnabled(skill, enabled: !skill.isEnabled) }
                            } label: {
                                Label(skill.isEnabled ? "停用" : "啟用", systemImage: skill.isEnabled ? "pause.circle" : "play.circle")
                            }
                            .tint(skill.isEnabled ? Primitive.gray : Primitive.blue)
                        }
                        .contextMenu {
                            Button {
                                Task { await store.setSkillEnabled(skill, enabled: !skill.isEnabled) }
                            } label: {
                                Label(skill.isEnabled ? "停用技能" : "啟用技能", systemImage: skill.isEnabled ? "pause.circle" : "play.circle")
                            }
                            Button {
                                Task { await store.setSkillLocked(skill, locked: !(skill.locked ?? false)) }
                            } label: {
                                Label((skill.locked ?? false) ? "解除鎖定" : "鎖定", systemImage: (skill.locked ?? false) ? "lock.open" : "lock")
                            }
                            Button {
                                UIPasteboard.general.string = skill.name
                            } label: {
                                Label("複製名稱", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                ForEach(SkillListFilter.allCases) { option in
                    FilterChip(title: option.title, isSelected: filter == option) {
                        filter = option
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    Task { await store.setSkillsEnabled(store.skills, enabled: true) }
                } label: {
                    Label("全部啟用", systemImage: "checkmark.circle")
                }
                .disabled(store.skills.isEmpty)

                Button {
                    Task {
                        await store.setSkillsEnabled(store.skills.filter { $0.isEnabled && $0.usageCount == 0 }, enabled: false)
                    }
                } label: {
                    Label("停用未使用的技能", systemImage: "circle.dashed")
                }
                .disabled(store.skills.filter { $0.isEnabled && $0.usageCount == 0 }.isEmpty)

                Divider()

                Button {
                    Task { await store.load(settings: settings) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: - Rows

    /// The skills grouped by the category the gateway reports.
    private var groups: [(category: String, skills: [SkillInfo])] {
        let filtered = store.skills
            .filter { skill in
                switch filter {
                case .all: return true
                case .enabled: return skill.isEnabled
                case .disabled: return !skill.isEnabled
                }
            }
            .filter { skill in
                let needle = CapabilityText.trimmed(query).lowercased()
                guard !needle.isEmpty else { return true }
                return skill.name.lowercased().contains(needle)
                    || (skill.description ?? "").lowercased().contains(needle)
                    || skill.categoryLabel.lowercased().contains(needle)
            }
            .sorted {
                if $0.usageCount != $1.usageCount { return $0.usageCount > $1.usageCount }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }

        let grouped = Dictionary(grouping: filtered, by: { $0.categoryLabel })
        return grouped
            .map { (category: $0.key, skills: $0.value) }
            .sorted { $0.category.localizedStandardCompare($1.category) == .orderedAscending }
    }
}

/// One skill row: the name, what it does, and the marks that make it
/// scannable without reading it.
private struct SkillRow: View {
    let skill: SkillInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(skill.name)
                    .font(Typo.body.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if skill.locked == true {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.textTertiary)
                        .accessibilityLabel("已鎖定")
                }
            }

            if let description = skill.description, !CapabilityText.trimmed(description).isEmpty {
                Text(description)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                StatusChip(
                    text: skill.isEnabled ? "已啟用" : "已停用",
                    kind: skill.isEnabled ? .running : .empty
                )
                TagPill(text: skill.categoryLabel, systemImage: "folder", tint: Primitive.violet)
                if skill.provenanceKind != .agent {
                    TagPill(
                        text: skill.provenanceKind.title,
                        systemImage: skill.provenanceKind.systemImage,
                        tint: Palette.textSecondary
                    )
                }
                if skill.usageCount > 0 {
                    TagPill(text: "用過 \(skill.usageCount) 次", systemImage: "chart.bar", tint: Palette.textSecondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
