import SwiftUI

/// One agent: the model it runs on, the skills it carries and the SOUL.md
/// that decides how it talks.
struct AgentDetailView: View {
    let profile: ProfileInfo
    let store: CapabilitiesStore

    @State private var soul = ""
    @State private var original = ""
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var isRenaming = false
    @State private var isDeleting = false

    private var current: ProfileInfo {
        store.profiles.first(where: { $0.name == profile.name }) ?? profile
    }

    private var isDirty: Bool { soul != original }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                header

                if let error = errorMessage {
                    InlineBanner(kind: .error, title: "操作失敗", message: error)
                }

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Metrics.space6)
                } else {
                    soulSection
                }
            }
            .frame(maxWidth: Metrics.columnPage)
            .padding(Metrics.gutter)
        }
        .background(Palette.canvas)
        .navigationTitle(current.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadSoul() }
        .safeAreaInset(edge: .bottom) { actionBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        isRenaming = true
                    } label: {
                        Label("重新命名", systemImage: "pencil")
                    }
                    if current.isDefault != true {
                        Button(role: .destructive) {
                            isDeleting = true
                        } label: {
                            Label("刪除代理", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isRenaming) {
            NavigationStack {
                AgentRenameSheet(current: current) { newName in
                    try await store.renameAgent(name: current.name, to: newName)
                }
            }
        }
        .confirmationDialog(
            "刪除這個代理？",
            isPresented: $isDeleting,
            titleVisibility: .visible
        ) {
            Button("刪除 \(current.displayTitle)", role: .destructive) {
                Task { await deleteAgent() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("代理的人格與技能會一併從閘道器移除，這個動作無法復原。")
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            HStack(spacing: 11) {
                InitialsAvatar(name: current.displayTitle, size: 44, seed: capabilitySeed(for: current.name))
                VStack(alignment: .leading, spacing: 4) {
                    Text(current.displayTitle)
                        .font(Typo.displaySM)
                        .foregroundStyle(Palette.textPrimary)
                    HStack(spacing: 6) {
                        if current.isDefault == true {
                            StatusChip(text: "預設", kind: .defaultChip)
                        }
                        if current.hasEnv == true {
                            TagPill(text: ".env", systemImage: "doc.text", tint: Palette.textSecondary)
                        }
                    }
                }
            }

            SurfaceCard {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    KeyValueRow(
                        key: "模型",
                        value: CapabilityText.trimmed(current.model).isEmpty
                            ? "未設定"
                            : CapabilityText.trimmed(current.model),
                        mono: true
                    )
                    if let provider = current.provider, !provider.isEmpty {
                        KeyValueRow(key: "供應商", value: provider, mono: true)
                    }
                    KeyValueRow(key: "技能", value: "\(current.skillCount ?? 0)")
                    if let path = current.path, !path.isEmpty {
                        KeyValueRow(key: "路徑", value: path, mono: true)
                    }
                }
            }
        }
    }

    // MARK: - Soul

    private var soulSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("SOUL.md",
                    subtitle: original.isEmpty ? "這個代理還沒有人格設定" : "決定這個代理怎麼說話"
                )

                TextEditor(text: $soul)
                    .font(Typo.mono)
                    .foregroundStyle(Palette.textPrimary)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 220)
                    .background(Palette.sunken)
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                    }
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                if isDirty {
                    Text("有尚未儲存的變更")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.warning)
                }
            }
        }
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            PrimaryButton(
                title: "儲存人格設定",
                systemImage: "square.and.arrow.down",
                isLoading: isSaving,
                isEnabled: isDirty
            ) {
                Task { await saveSoul() }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space2)
        .padding(.bottom, Metrics.space2)
        .background(.bar)
    }

    // MARK: - Loading

    private func loadSoul() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let content = try await store.profileSoul(name: current.name)
            soul = content
            original = content
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func saveSoul() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            try await store.saveProfileSoul(name: current.name, content: soul)
            original = soul
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func deleteAgent() async {
        do {
            try await store.deleteAgent(name: current.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Create sheet

/// The sheet that creates an agent on the gateway.
struct AgentCreateSheet: View {
    var onCreate: (String, String?, Bool) async throws -> Void

    @State private var name = ""
    @State private var soul = ""
    @State private var cloneFromDefault = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var trimmedName: String { CapabilityText.trimmed(name) }

    var body: some View {
        Form {
            Section {
                TextField("名稱", text: $name)
                    .font(Typo.field)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("名稱")
            } footer: {
                Text("\(ProfileName.hint)建立後就是這個代理的識別碼。")
            }

            Section {
                Toggle("複製預設代理的技能", isOn: $cloneFromDefault)
            } footer: {
                Text("新代理會先帶著預設代理的技能開始運作。")
            }

            Section {
                TextEditor(text: $soul)
                    .font(Typo.mono)
                    .frame(minHeight: 140)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } header: {
                Text("SOUL.md")
            } footer: {
                Text("可以留空，之後再編輯。")
            }

            if let error = errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "建立失敗", message: error)
                }
            }
        }
        .navigationTitle("新增代理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("建立") { Task { await create() } }
                    .disabled(!ProfileName.isValid(trimmedName) || isSaving)
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    private func create() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            try await onCreate(
                trimmedName,
                CapabilityText.trimmed(soul).isEmpty ? nil : soul,
                cloneFromDefault
            )
            dismiss()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

// MARK: - Rename sheet

/// The sheet that renames an agent.
struct AgentRenameSheet: View {
    let current: ProfileInfo?
    var onRename: (String) async throws -> Void

    @State private var name = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var trimmedName: String { CapabilityText.trimmed(name) }

    var body: some View {
        Form {
            Section {
                TextField("名稱", text: $name)
                    .font(Typo.field)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("新的名稱")
            } footer: {
                Text(ProfileName.hint)
            }

            if let error = errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "重新命名失敗", message: error)
                }
            }
        }
        .navigationTitle("重新命名")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") { Task { await rename() } }
                    .disabled(!ProfileName.isValid(trimmedName) || isSaving)
            }
        }
        .onAppear {
            name = current?.name ?? ""
        }
    }

    @Environment(\.dismiss) private var dismiss

    private func rename() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            try await onRename(trimmedName)
            dismiss()
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}
