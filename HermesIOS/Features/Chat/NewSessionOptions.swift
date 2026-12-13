import Foundation
import SwiftUI

/// The options one new conversation starts with.
///
/// The desktop's fresh chat names its model and its folder before the first
/// message — the folder in the composer's workspace pill
/// (apps/desktop/src/app/chat/composer/controls.tsx:339-346), the model in
/// the composer's model pill — and ships both with the create
/// (apps/desktop/src/app/session/hooks/use-session-actions/session-create-request.ts:180-197).
///
/// The picks are that conversation's own. The model rides the create as the
/// session's override (session-create-request.ts:137-139, :190-192) and the
/// folder as an explicit cwd (session-create-request.ts:183-186), so the
/// profile's own model default and its configured working directory are left
/// exactly as they were
/// (gateway/session_policy.py:458-460, :494-495).
///
/// This sheet is the phone's answer. The desktop picks these on a composer
/// row that is already on screen; the phone has no composer row for a
/// conversation that does not exist yet, so the picks are made first.
struct NewSessionOptionsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// The model this conversation starts with. `nil` keeps the profile's own
    /// default — the desktop's "no manual pick" case, where the create sends
    /// no model at all (session-create-request.ts:137-139).
    @State private var model: ModelPick?
    /// The folder this conversation starts in. Empty keeps the remembered
    /// default (Core/Storage/SessionWorkspace).
    @State private var workingDirectory = ""
    @State private var isBrowsing = false
    /// What the surface that opened this sheet does once the conversation
    /// starts — the drawer closes, the session list switches to the chat.
    var onStart: () -> Void = { }

    private var server: String? { settings.normalizedServerURL?.absoluteString }

    /// The folder a new conversation starts in when nothing is picked: the
    /// remembered default, else the folder the open conversation runs in.
    private var browserRoot: String {
        let remembered = SessionWorkspace.remembered(server: server)
        if !remembered.isEmpty { return remembered }
        if !workingDirectory.isEmpty { return workingDirectory }
        if let currentID = store.currentSessionID,
           let session = store.sessions.first(where: { $0.id == currentID }),
           let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cwd.isEmpty
        {
            return cwd
        }
        return "/"
    }

    /// The remembered default, the folder every other new conversation uses.
    ///
    /// The desktop keeps the same thing in its own host settings
    /// (apps/desktop/src/store/session.ts:347-363, :1885-1890) and ships it
    /// with the create; the phone remembers it per connection
    /// (Core/Storage/SessionWorkspace).
    private var remembered: String {
        SessionWorkspace.remembered(server: server)
    }

    /// The projects that carry a folder a new conversation can start in.
    ///
    /// The desktop's project rows open a conversation in the project's own
    /// folder (apps/desktop/src/app/chat/sidebar/projects/workspace-group.tsx:171),
    /// and the gateway reports the same folders in `projects.list`.
    private var projectFolders: [ProjectFolder] {
        store.projects.compactMap { project in
            guard let path = project.rootPath, !path.isEmpty else { return nil }
            return ProjectFolder(project: project, path: path)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                modelSection
                workingDirectorySection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("新對話")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始對話") { start() }
                        // Switching away mid-turn would drop the rest of its
                        // events; the store refuses it as well.
                        .disabled(store.isStreaming)
                }
            }
            .sheet(isPresented: $isBrowsing) {
                WorkspaceFolderPickerView(initialPath: browserRoot) { path in
                    workingDirectory = path
                }
            }
        }
    }

    // MARK: - Model

    private var modelSection: some View {
        Section {
            NavigationLink {
                NewSessionModelList(selection: $model)
            } label: {
                HStack {
                    Text("使用的模型")
                    Spacer(minLength: 12)
                    Text(modelSummary)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("模型")
        } footer: {
            Text("這場對話會用這個模型，設定裡的預設模型不會被改動。桌面版的新對話在送出第一句話之前就可以挑模型，挑選只隨著這場對話一起送給閘道器。")
        }
    }

    private var modelSummary: String {
        guard let model else { return "沿用設定的模型" }
        if let provider = model.provider, !provider.isEmpty {
            return "\(model.model) · \(provider)"
        }
        return model.model
    }

    // MARK: - Working directory

    private var workingDirectorySection: some View {
        Section {
            Button {
                workingDirectory = ""
            } label: {
                optionRow(
                    title: "沿用預設工作目錄",
                    detail: remembered.isEmpty ? "閘道器自己的預設" : remembered,
                    systemImage: "folder",
                    isSelected: workingDirectory.isEmpty
                )
            }
            .buttonStyle(.plain)

            ForEach(projectFolders) { entry in
                Button {
                    workingDirectory = entry.path
                } label: {
                    optionRow(
                        title: entry.project.name,
                        detail: entry.path,
                        systemImage: "square.folder",
                        isSelected: workingDirectory == entry.path
                    )
                }
                .buttonStyle(.plain)
            }

            Button {
                isBrowsing = true
            } label: {
                Label("瀏覽資料夾…", systemImage: "folder.badge.gearshape")
            }

            VStack(alignment: .leading, spacing: 6) {
                TextField("或輸入絕對路徑", text: $workingDirectory)
                    .font(Typo.field)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Text("這是閘道器主機上的路徑，不是手機上的資料夾。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            if !workingDirectory.isEmpty && !workingDirectory.hasPrefix("/") {
                InlineBanner(
                    kind: .warning,
                    title: "需要絕對路徑",
                    message: "閘道器只接受閘道器主機上的絕對路徑，例如 /srv/work。"
                )
                .listRowSeparator(.hidden)
            }
        } header: {
            Text("工作目錄")
        } footer: {
            Text("這場對話會在這個資料夾開始，其他新對話不受影響。閘道器會拒絕不存在或不是絕對路徑的目錄。")
        }
    }

    private func optionRow(
        title: String,
        detail: String,
        systemImage: String,
        isSelected: Bool
    ) -> some View {
        HStack(spacing: 11) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(Palette.textTertiary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(detail)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Primitive.blue)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Start

    private func start() {
        store.startNewSession(model: model, workingDirectory: workingDirectory)
        onStart()
        dismiss()
    }
}

/// One project folder a new conversation can start in.
private struct ProjectFolder: Identifiable {
    var project: HermesProject
    var path: String

    var id: String { project.id }
}

/// The models one new conversation can start with.
///
/// The desktop's model menu lists the gateway's providers and the models
/// under each one; the phone's chat picker (Features/Chat/ModelPickerSheet.swift)
/// is the same list. This one picks for the conversation that is about to
/// start instead of switching the live one.
struct NewSessionModelList: View {
    @Environment(HermesStore.self) private var store

    @Binding var selection: ModelPick?

    @State private var query = ""
    @State private var isLoading = false
    @State private var error: String?

    private var providers: [ModelOptionProvider] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.modelProviders }
        return store.modelProviders.filter { provider in
            provider.displayName.localizedCaseInsensitiveContains(trimmed)
                || (provider.models ?? []).contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        List {
            if isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("讀取模型中…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            if let error {
                Section {
                    InlineBanner(kind: .error, title: "讀不到模型", message: error)
                        .listRowSeparator(.hidden)
                }
            }

            Section {
                Button {
                    selection = nil
                } label: {
                    HStack {
                        Text("沿用設定的模型")
                            .font(Typo.body)
                            .foregroundStyle(Palette.textPrimary)
                        Spacer(minLength: 0)
                        if selection == nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Primitive.blue)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } footer: {
                Text("不選模型時，閘道器會用這個設定檔自己的模型。")
            }

            ForEach(providers) { provider in
                Section {
                    ForEach(models(of: provider), id: \.self) { model in
                        Button {
                            selection = ModelPick(provider: provider.slug, model: model)
                        } label: {
                            row(model: model, provider: provider)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(ModelDisplay.providerDisplayNames[provider.slug.lowercased()] ?? provider.displayName)
                        if provider.authenticated == false {
                            StatusChip(text: "未驗證", kind: .warning)
                        }
                    }
                } footer: {
                    if let warning = provider.warning, !warning.isEmpty {
                        Text(warning)
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "搜尋模型")
        .overlay {
            if store.modelProviders.isEmpty && !isLoading && error == nil {
                EmptyStateView(
                    systemImage: "cube.transparent",
                    title: "尚未載入模型",
                    message: "連線到 Hermes 伺服器後，這裡會列出可用的模型。",
                    actionTitle: "重新載入"
                ) {
                    reload()
                }
            } else if providers.isEmpty && !isLoading && error == nil {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到模型",
                    message: "換個關鍵字試試。"
                )
            }
        }
        .navigationTitle("選擇模型")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func models(of provider: ModelOptionProvider) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = provider.models ?? []
        guard !trimmed.isEmpty else { return all }
        let matched = all.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return matched.isEmpty ? all : matched
    }

    private func row(model: String, provider: ModelOptionProvider) -> some View {
        let parts = ModelDisplay.displayParts(model)
        return HStack(spacing: 11) {
            InitialsAvatar(
                name: model,
                size: 30,
                seed: UInt64(abs(model.hashValue))
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(parts.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    if !parts.tag.isEmpty {
                        Text(parts.tag)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                if let source = provider.source, !source.isEmpty {
                    Text(source)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            Spacer(minLength: 0)
            if selection?.model == model && selection?.provider == provider.slug {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Primitive.blue)
            }
        }
        .contentShape(Rectangle())
    }

    private func reload() {
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            if let failure = await store.loadModelProviders() {
                error = failure
            }
        }
    }
}
