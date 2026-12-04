import SwiftUI

/// The agents one gateway serves.
///
/// The desktop calls them profiles; a phone shows them as people — the
/// agent's own SOUL.md, the model it runs on and the skills it carries.
struct AgentsListView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = CapabilitiesStore()
    @State private var query = ""
    @State private var isCreating = false
    @State private var isRenaming = false
    @State private var renameTarget: ProfileInfo?
    @State private var deleteTarget: ProfileInfo?

    var body: some View {
        content
            .navigationTitle("代理")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋代理")
            .refreshable { await store.load(settings: settings) }
            .task { await store.load(settings: settings) }
            .toolbar { toolbarContent }
            .sheet(isPresented: $isCreating) {
                NavigationStack { createSheet }
            }
            .sheet(isPresented: $isRenaming) {
                NavigationStack { renameSheet }
            }
            .confirmationDialog(
                "刪除這個代理？",
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = deleteTarget {
                    Button("刪除 \(target.title)", role: .destructive) {
                        Task { await delete(target) }
                    }
                }
                Button("取消", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("代理的人格與技能會一併從閘道器移除，這個動作無法復原。")
            }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.profiles.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.profiles.isEmpty {
            if let error = store.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法讀取代理",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await store.load(settings: settings) }
                }
            } else {
                EmptyStateView(
                    systemImage: "person.2.fill",
                    title: "尚無代理",
                    message: "這個閘道器還沒有建立任何代理。",
                    actionTitle: "新增代理"
                ) {
                    isCreating = true
                }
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
                ForEach(filteredProfiles) { profile in
                    NavigationLink {
                        AgentDetailView(profile: profile, store: store)
                    } label: {
                        AgentRow(profile: profile)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            renameTarget = profile
                            isRenaming = true
                        } label: {
                            Label("重新命名", systemImage: "pencil")
                        }
                        .tint(Primitive.blue)

                        if profile.isDefault != true {
                            Button(role: .destructive) {
                                deleteTarget = profile
                            } label: {
                                Label("刪除", systemImage: "trash")
                            }
                        }
                    }
                    .contextMenu {
                        Button {
                            renameTarget = profile
                            isRenaming = true
                        } label: {
                            Label("重新命名", systemImage: "pencil")
                        }
                        if profile.isDefault != true {
                            Button(role: .destructive) {
                                deleteTarget = profile
                            } label: {
                                Label("刪除代理", systemImage: "trash")
                            }
                        }
                    }
                }
            } header: {
                Text("代理")
            } footer: {
                Text("預設代理不能刪除；重新命名它只會改掉顯示名稱。")
            }
        }
        .listStyle(.insetGrouped)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isCreating = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("新增代理")
        }
    }

    // MARK: - Sheets

    private var createSheet: some View {
        AgentCreateSheet { name, soul, cloneFromDefault in
            try await store.createAgent(name: name, soul: soul, cloneFromDefault: cloneFromDefault)
        }
    }

    private var renameSheet: some View {
        AgentRenameSheet(current: renameTarget) { newName in
            guard let target = renameTarget else { return }
            try await store.renameAgent(name: target.name, to: newName)
        }
    }

    // MARK: - Actions

    private func delete(_ profile: ProfileInfo) async {
        deleteTarget = nil
        do {
            try await store.deleteAgent(name: profile.name)
        } catch {
            store.report(error)
        }
    }

    private var filteredProfiles: [ProfileInfo] {
        let needle = CapabilityText.trimmed(query).lowercased()
        return store.profiles
            .filter { profile in
                guard !needle.isEmpty else { return true }
                return profile.name.lowercased().contains(needle)
                    || profile.displayTitle.lowercased().contains(needle)
                    || CapabilityText.trimmed(profile.model).lowercased().contains(needle)
            }
            .sorted { left, right in
                if left.isDefault != right.isDefault { return left.isDefault == true }
                return left.title.localizedStandardCompare(right.title) == .orderedAscending
            }
    }
}

/// One agent row: who it is, what it runs on, what it carries.
private struct AgentRow: View {
    let profile: ProfileInfo

    var body: some View {
        HStack(spacing: 11) {
            InitialsAvatar(name: profile.displayTitle, size: 36, seed: capabilitySeed(for: profile.name))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(profile.displayTitle)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if profile.isDefault == true {
                        StatusChip(text: "預設", kind: .defaultChip)
                    }
                    if profile.hasEnv == true {
                        TagPill(text: ".env", systemImage: "doc.text", tint: Palette.textSecondary)
                    }
                }

                if let model = profile.model, !model.isEmpty {
                    HStack(spacing: 5) {
                        Text(model)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textTertiary)
                        if let provider = profile.provider, !provider.isEmpty {
                            Text("· \(provider)")
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textQuaternary)
                        }
                    }
                }

                if let count = profile.skillCount, count > 0 {
                    Text("\(count) 個技能")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
