import SwiftUI

/// The agents one gateway serves.
///
/// The desktop calls them profiles; a phone shows them as people — the
/// agent's own SOUL.md, the model it runs on and the skills it carries.
struct AgentsListView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = CapabilitiesStore()
    @State private var sections = AgentSectionStore()
    @State private var query = ""
    @State private var isCreating = false
    @State private var isRenaming = false
    @State private var renameTarget: ProfileInfo?
    @State private var deleteTarget: ProfileInfo?
    @State private var isAddingSection = false
    @State private var newSectionName = ""
    @State private var movingTarget: ProfileInfo?
    @State private var renamingSection: AgentSection?

    var body: some View {
        content
            .navigationTitle("代理")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋代理")
            .refreshable {
                await store.load(settings: settings)
                // A load that failed keeps the previous list, which is still
                // empty before the first success; pruning against it would
                // erase every agent the user filed. Only a successful read —
                // an empty one included — may prune.
                if store.profilesLoaded { sections.prune(against: store.profiles) }
            }
            .task {
                await store.load(settings: settings)
                if store.profilesLoaded { sections.prune(against: store.profiles) }
            }
            .toolbar { toolbarContent }
            .sheet(isPresented: $isCreating) {
                NavigationStack { createSheet }
            }
            .sheet(isPresented: $isRenaming) {
                NavigationStack { renameSheet }
            }
            .sheet(item: $archiveTarget) { profile in
                ProfileArchiveView(profile: profile)
            }
            .alert("新增 Section", isPresented: $isAddingSection) {
                TextField("名稱", text: $newSectionName)
                Button("建立") {
                    sections.addSection(named: newSectionName)
                    newSectionName = ""
                }
                Button("取消", role: .cancel) { newSectionName = "" }
            }
            .alert(
                "重新命名 Section",
                isPresented: Binding(
                    get: { renamingSection != nil },
                    set: { if !$0 { renamingSection = nil } }
                )
            ) {
                TextField("名稱", text: $newSectionName)
                Button("儲存") {
                    if let section = renamingSection {
                        sections.renameSection(id: section.id, to: newSectionName)
                    }
                    renamingSection = nil
                    newSectionName = ""
                }
                Button("取消", role: .cancel) {
                    renamingSection = nil
                    newSectionName = ""
                }
            }
            .confirmationDialog(
                "移到哪個 Section？",
                isPresented: Binding(
                    get: { movingTarget != nil },
                    set: { if !$0 { movingTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(sections.sections) { section in
                    Button(section.name) {
                        if let target = movingTarget {
                            sections.move(agent: target.name, to: section.id)
                        }
                        movingTarget = nil
                    }
                }
                Button("不分類") {
                    if let target = movingTarget {
                        sections.move(agent: target.name, to: nil)
                    }
                    movingTarget = nil
                }
                Button("取消", role: .cancel) { movingTarget = nil }
            } message: {
                Text(movingTarget?.title ?? "")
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

            ForEach(sections.sections) { section in
                Section {
                    // A collapsed section shows its header and nothing else —
                    // the chevron used to turn without the rows following.
                    if section.collapsed {
                        Text("已收合（\(section.agents.count) 個代理）")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    } else if sections.agents(in: section, from: filteredProfiles).isEmpty {
                        Text("這個 Section 還沒有代理")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    ForEach(section.collapsed ? [] : sections.agents(in: section, from: filteredProfiles)) { profile in
                        NavigationLink {
                            AgentDetailView(profile: profile, store: store)
                        } label: {
                            AgentRow(profile: profile)
                        }
                        .swipeActions(edge: .trailing) { profileActions(profile) }
                        .contextMenu { profileMenu(profile) }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                sections.toggleCollapsed(id: section.id)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: section.collapsed ? "chevron.right" : "chevron.down")
                                    .font(.system(size: 10, weight: .bold))
                                Text(section.name)
                                Text("\(section.agents.count)")
                                    .font(Typo.meta)
                                Spacer(minLength: 0)
                            }
                            // The whole header row is the target: a label-sized
                            // button is missed by a tap anywhere else on the row.
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // A long press on a header button only fires the button,
                        // so the section's own actions get a control of their own.
                        Menu {
                            Button {
                                newSectionName = section.name
                                renamingSection = section
                            } label: {
                                Label("重新命名 Section", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                sections.removeSection(id: section.id)
                            } label: {
                                Label("刪除 Section", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Palette.textTertiary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Section 動作")
                    }
                }
            }

            if !unfiledProfiles.isEmpty {
            Section {
                ForEach(unfiledProfiles) { profile in
                    NavigationLink {
                        AgentDetailView(profile: profile, store: store)
                    } label: {
                        AgentRow(profile: profile)
                    }
                    .swipeActions(edge: .trailing) { profileActions(profile) }
                    .contextMenu { profileMenu(profile) }
                }
            } header: {
                Text(sections.sections.isEmpty ? "代理" : "未分類")
            } footer: {
                Text("預設代理不能刪除；重新命名它只會改掉顯示名稱。")
            }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// The agents that are in no section.
    private var unfiledProfiles: [ProfileInfo] {
        sections.unfiled(from: filteredProfiles)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    isCreating = true
                } label: {
                    Label("新增代理", systemImage: "person.badge.plus")
                }
                Button {
                    newSectionName = ""
                    isAddingSection = true
                } label: {
                    Label("新增 Section", systemImage: "folder.badge.plus")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("新增")
        }
    }

    @ViewBuilder
    private func profileActions(_ profile: ProfileInfo) -> some View {
        Button {
            renameTarget = profile
            isRenaming = true
        } label: {
            Label("重新命名", systemImage: "pencil")
        }
        .tint(Primitive.blue)

        Button {
            movingTarget = profile
        } label: {
            Label("移到 Section", systemImage: "folder")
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

    /// The profile whose archive sheet is open, if any.
    @State private var archiveTarget: ProfileInfo?

    @ViewBuilder
    private func profileMenu(_ profile: ProfileInfo) -> some View {
        Button {
            renameTarget = profile
            isRenaming = true
        } label: {
            Label("重新命名", systemImage: "pencil")
        }
        Button {
            movingTarget = profile
        } label: {
            Label("移到 Section", systemImage: "folder")
        }
        // The desktop puts the archive actions in the same profile menu
        // (apps/desktop/src/app/chat/sidebar/profile-switcher.tsx:1731).
        Button {
            archiveTarget = profile
        } label: {
            Label("匯出／匯入設定檔", systemImage: "archivebox")
        }
        if profile.isDefault != true {
            Button(role: .destructive) {
                deleteTarget = profile
            } label: {
                Label("刪除代理", systemImage: "trash")
            }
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
