import SwiftUI
import UIKit

/// The toolsets one agent can call.
///
/// The desktop sorts them into shelves by what they let the agent do; a
/// phone keeps the shelves and adds the switches a thumb can reach.
struct ToolsetsListView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = CapabilitiesStore()
    @State private var query = ""
    @State private var filter: ToolsetListFilter = .all

    var body: some View {
        content
            .navigationTitle("工具集")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋工具集或工具")
            .refreshable { await store.load(settings: settings) }
            .task { await store.load(settings: settings) }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.toolsets.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.toolsets.isEmpty {
            if let error = store.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法讀取工具集",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await store.load(settings: settings) }
                }
            } else {
                EmptyStateView(
                    systemImage: "wrench.and.screwdriver.fill",
                    title: "尚無工具集",
                    message: "這個閘道器還沒有回報任何工具集。"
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

            ForEach(shelves, id: \.theme) { shelf in
                Section(shelf.theme.title) {
                    ForEach(shelf.toolsets) { toolset in
                        NavigationLink {
                            ToolsetDetailView(toolset: toolset, store: store)
                        } label: {
                            ToolsetRow(toolset: toolset)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                Task { await store.setToolsetEnabled(toolset, enabled: !toolset.isEnabled) }
                            } label: {
                                Label(toolset.isEnabled ? "停用" : "啟用", systemImage: toolset.isEnabled ? "pause.circle" : "play.circle")
                            }
                            .tint(toolset.isEnabled ? Primitive.gray : Primitive.blue)
                        }
                        .contextMenu {
                            Button {
                                Task { await store.setToolsetEnabled(toolset, enabled: !toolset.isEnabled) }
                            } label: {
                                Label(toolset.isEnabled ? "停用工具集" : "啟用工具集", systemImage: toolset.isEnabled ? "pause.circle" : "play.circle")
                            }
                            Button {
                                UIPasteboard.general.string = toolset.name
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
                ForEach(ToolsetListFilter.allCases) { option in
                    FilterChip(title: option.title, isSelected: filter == option) {
                        filter = option
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Rows

    /// The toolsets grouped into the desktop's shelves.
    private var shelves: [(theme: ToolsetTheme, toolsets: [ToolsetInfo])] {
        let filtered = store.toolsets
            .filter { toolset in
                switch filter {
                case .all: return true
                case .enabled: return toolset.isEnabled
                case .needsSetup: return toolset.configured == false
                }
            }
            .filter { toolset in
                let needle = CapabilityText.trimmed(query).lowercased()
                guard !needle.isEmpty else { return true }
                return toolset.name.lowercased().contains(needle)
                    || toolset.displayTitle.lowercased().contains(needle)
                    || CapabilityText.trimmed(toolset.description).lowercased().contains(needle)
                    || toolset.toolNames.contains { $0.lowercased().contains(needle) }
            }
            .sorted {
                $0.displayLabel.localizedStandardCompare($1.displayLabel) == .orderedAscending
            }

        return ToolsetTheme.allCases.compactMap { theme in
            let members = filtered.filter { ToolsetTheme.theme(for: $0) == theme }
            guard !members.isEmpty else { return nil }
            return (theme: theme, toolsets: members)
        }
    }
}

/// One toolset row: its name, what it does, and the tools it brings.
private struct ToolsetRow: View {
    let toolset: ToolsetInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(toolset.displayTitle)
                    .font(Typo.body.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if toolset.configured == false {
                    StatusChip(text: "需要設定", kind: .warning)
                }
            }

            if let description = toolset.description, !CapabilityText.trimmed(description).isEmpty {
                Text(description)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                StatusChip(
                    text: toolset.isEnabled ? "已啟用" : "已停用",
                    kind: toolset.isEnabled ? .running : .empty
                )
                if !toolset.toolNames.isEmpty {
                    TagPill(
                        text: "\(toolset.toolNames.count) 個工具",
                        systemImage: "hammer",
                        tint: Palette.textSecondary
                    )
                }
            }
        }
        .padding(.vertical, 4)
    }
}
