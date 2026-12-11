import SwiftUI

/// The sessions screen — the desktop Sessions settings page.
///
/// The desktop remembers a default project folder in its own host settings and
/// ships it with every fresh chat (store/session.ts, session-create-request.ts).
/// The phone has no host filesystem, so the folder is the gateway one, and it
/// is picked through the gateway own directory listing.
struct SessionsSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var client = HermesClient()
    @State private var draft = ""
    @State private var isChecking = false
    @State private var error: String?
    @State private var notice: String?
    @State private var isBrowsing = false

    private var server: String? { settings.normalizedServerURL?.absoluteString }

    private var remembered: String { SessionWorkspace.remembered(server: server) }

    /// Where the folder browser starts: the remembered folder, else the
    /// workspace the open conversation runs in.
    private var browserRoot: String {
        if !remembered.isEmpty { return remembered }
        if let currentID = store.currentSessionID,
           let session = store.sessions.first(where: { $0.id == currentID }),
           let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cwd.isEmpty
        {
            return cwd
        }
        return "/"
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("預設工作目錄")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text("新對話會在這個資料夾開始。留空時沿用閘道器自己的預設工作目錄。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)

                    TextField("閘道器主機上的絕對路徑", text: $draft)
                        .font(Typo.field)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    HStack(spacing: 14) {
                        Button("儲存") { save() }
                            .font(Typo.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(Primitive.blue)
                            .disabled(isChecking || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("瀏覽") { isBrowsing = true }
                            .font(Typo.caption)
                            .buttonStyle(.plain)
                            .foregroundStyle(Primitive.blue)
                            .disabled(isChecking)
                        if !remembered.isEmpty {
                            Button("清除") { clear() }
                                .font(Typo.caption)
                                .buttonStyle(.plain)
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }

                    if isChecking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("確認資料夾中…")
                                .font(Typo.meta)
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                SettingsSectionLabel(title: "工作目錄")
            } footer: {
                Text("這是閘道器主機上的絕對路徑，不是手機上的資料夾。桌面版把預設專案資料夾記在主機的設定裡，新建對話時一併帶過去；手機端同樣在建立工作階段時送出這個目錄，閘道器會拒絕不存在或不是絕對路徑的目錄。")
            }

            if let error {
                Section {
                    InlineBanner(kind: .error, title: "這個目錄不能用", message: error)
                        .listRowSeparator(.hidden)
                }
            }
            if let notice {
                Section {
                    InlineBanner(kind: .success, title: "已記住", message: notice)
                        .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("工作階段")
        .task {
            draft = remembered
        }
        .sheet(isPresented: $isBrowsing) {
            WorkspaceFolderPickerView(initialPath: browserRoot) { path in
                draft = path
                save()
            }
        }
    }

    /// The gateway has to accept the path: it refuses a directory that does
    /// not exist, and a new chat with a bad cwd never opens.
    private func save() {
        let path = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        error = nil
        notice = nil
        guard !path.isEmpty else { return }
        guard path.hasPrefix("/") else {
            error = "請填閘道器主機上的絕對路徑，例如 /srv/work。"
            return
        }
        isChecking = true
        Task {
            defer { isChecking = false }
            await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
            do {
                let listing = try await client.fsList(path: path)
                if let slug = listing.error {
                    error = "閘道器讀不到這個資料夾（\(slug)）。"
                    return
                }
                SessionWorkspace.remember(path, server: server)
                notice = "新對話會在 \(path) 開始。"
            } catch let failure {
                error = HermesStore.describe(failure)
            }
        }
    }

    private func clear() {
        SessionWorkspace.remember("", server: server)
        draft = ""
        error = nil
        notice = "已清除，新對話會沿用閘道器自己的預設工作目錄。"
    }
}

/// The gateway directory browser — the phone answer to the desktop folder
/// picker for the default project directory.
struct WorkspaceFolderPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    let initialPath: String
    let onPick: (String) -> Void

    @State private var stack: [String] = []

    var body: some View {
        NavigationStack(path: $stack) {
            WorkspaceFolderLevel(path: initialPath) { path in
                onPick(path)
                dismiss()
            }
            .navigationTitle(initialPath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .navigationDestination(for: String.self) { path in
                WorkspaceFolderLevel(path: path) { picked in
                    onPick(picked)
                    dismiss()
                }
                .navigationTitle(path)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

/// One level of the directory browser.
private struct WorkspaceFolderLevel: View {
    let path: String
    let onPick: (String) -> Void

    @Environment(AppSettings.self) private var settings

    @State private var client = HermesClient()
    @State private var entries: [FSEntry] = []
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button {
                    onPick(path)
                } label: {
                    Label("使用這個資料夾", systemImage: "checkmark.circle.fill")
                }
                .foregroundStyle(Primitive.blue)
                if let parent {
                    NavigationLink(value: parent) {
                        Label("上層資料夾", systemImage: "arrow.up.circle.fill")
                    }
                }
            }

            if isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("讀取中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            } else if let error {
                InlineBanner(kind: .error, title: "讀不到這個資料夾", message: error)
                    .listRowSeparator(.hidden)
            } else if directories.isEmpty {
                EmptyStateView(
                    systemImage: "folder",
                    title: "沒有子資料夾",
                    message: "這個資料夾下面沒有可以進入的資料夾。"
                )
                .listRowSeparator(.hidden)
            } else {
                ForEach(directories, id: \.path) { entry in
                    NavigationLink(value: entry.path) {
                        Label(entry.name, systemImage: "folder.fill")
                    }
                }
            }
        }
        .task { await load() }
    }

    /// The folder above, so a path too deep to walk back out of still has a
    /// way up.
    private var parent: String? {
        guard path != "/" else { return nil }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return nil }
        let parent = String(trimmed[trimmed.startIndex..<slash])
        return parent.isEmpty ? "/" : parent
    }

    private var directories: [FSEntry] {
        entries.filter { $0.isDirectory == true }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        do {
            let listing = try await client.fsList(path: path)
            if let slug = listing.error {
                entries = []
                error = "閘道器回報 \(slug)。"
                return
            }
            entries = listing.entries ?? []
        } catch let failure {
            entries = []
            error = HermesStore.describe(failure)
        }
    }
}
