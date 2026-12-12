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
    @State private var config = SettingsStore()
    @State private var draft = ""
    @State private var isChecking = false
    @State private var error: String?
    @State private var notice: String?
    @State private var isBrowsing = false
    @State private var archiveError: String?
    @State private var archiveNotice: String?

    /// The idle days the desktop falls back to when the gateway holds no
    /// usable value (apps/desktop/src/app/settings/auto-archive.ts:7).
    private static let defaultAutoArchiveDays = 3

    /// The periods the desktop's select offers
    /// (apps/desktop/src/app/settings/auto-archive.ts:10).
    private static let autoArchivePeriods = [1, 3, 7, 14, 30, 90]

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

            archiveSection

            // The desktop's settings keeps a page of its own for the archived
            // conversations (sessions-settings.tsx:70); this is the phone's
            // door to the same list (G6).
            Section {
                NavigationLink {
                    ArchivedSessionsSettingsView()
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("已封存對話")
                            .font(Typo.body)
                            .foregroundStyle(Palette.textPrimary)
                        Text("檢視封存的對話，可以取消封存或永久刪除。")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }

            if let archiveError {
                Section {
                    InlineBanner(kind: .error, title: "無法更新自動封存設定", message: archiveError)
                        .listRowSeparator(.hidden)
                }
            }
            if let archiveNotice {
                Section {
                    InlineBanner(kind: .success, title: "已更新", message: archiveNotice)
                        .listRowSeparator(.hidden)
                }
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
            await config.configure(with: settings)
            // The shared config belongs to the profile the phone is on, the
            // same way the desktop writes it into the active profile's scope.
            await config.setProfile(store.activeProfileName)
            await config.load()
            draft = remembered
        }
        .refreshable { await config.load() }
        .sheet(isPresented: $isBrowsing) {
            WorkspaceFolderPickerView(initialPath: browserRoot) { path in
                draft = path
                save()
            }
        }
    }

    // MARK: - Auto archive

    /// The desktop's auto-archive setting — the opt-in sweep that soft-hides
    /// conversations nobody has touched (apps/desktop/src/app/settings/auto-archive.ts:22-25).
    /// The policy itself lives in the backend (`sessions.auto_archive` in
    /// config.yaml plus `session_retention.run_auto_archive`), so the phone
    /// only writes the two config keys and the gateway does the sweep.
    private var archiveSection: some View {
        Section {
            if config.isLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("讀取設定中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            } else {
                Toggle(isOn: Binding(
                    get: { isAutoArchiveOn },
                    set: { newValue in Task { await saveAutoArchive(enabled: newValue, days: autoArchiveDays) } }
                )) {
                    Text("自動封存閒置對話")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                }

                if isAutoArchiveOn {
                    Picker("封存時間", selection: Binding(
                        get: { autoArchiveDays },
                        set: { newValue in Task { await saveAutoArchive(enabled: true, days: newValue) } }
                    )) {
                        ForEach(archivePeriods, id: \.self) { days in
                            Text("\(days) 天後").tag(days)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
        } header: {
            SettingsSectionLabel(title: "自動封存")
        } footer: {
            Text("自動封存你一段時間未使用的對話。已釘選的對話永遠不會被封存，也不會刪除任何內容——封存的對話留在閘道器裡，桌面版與網頁版的封存區看得到它們。閘道器每小時檢查一次，超過上面設定的天數沒有活動的對話就會被收進封存區。")
        }
    }

    /// The idle days before the sweep hides a session — the desktop's rule: a
    /// finite value above zero, rounded, otherwise the default of 3
    /// (apps/desktop/src/app/settings/auto-archive.ts:47-50).
    private var autoArchiveDays: Int {
        guard let raw = config.number(at: "sessions.auto_archive_days"),
              raw.isFinite,
              raw > 0
        else { return Self.defaultAutoArchiveDays }
        return Int(raw.rounded())
    }

    private var isAutoArchiveOn: Bool {
        config.bool(at: "sessions.auto_archive") ?? false
    }

    /// The periods the desktop's select offers, plus the value the gateway
    /// already holds when it is not one of them
    /// (apps/desktop/src/app/settings/auto-archive.ts:10 and the redesign's
    /// AutoArchivePeriodRow, app/settings/sessions-settings.tsx:337).
    private var archivePeriods: [Int] {
        Array(Set(Self.autoArchivePeriods + [autoArchiveDays])).sorted()
    }

    private func saveAutoArchive(enabled: Bool, days: Int) async {
        archiveError = nil
        archiveNotice = nil
        // The desktop writes both keys of the section in one sparse patch
        // (apps/desktop/src/app/settings/auto-archive.ts:66-85); the gateway
        // deep-merges what it is given, so two leaf writes land the same way.
        guard await config.set("sessions.auto_archive_days", to: .number(Double(days))) else {
            archiveError = config.errorMessage ?? "閘道器沒有接受這個設定。"
            return
        }
        guard await config.set("sessions.auto_archive", to: .bool(enabled)) else {
            archiveError = config.errorMessage ?? "閘道器沒有接受這個設定。"
            return
        }
        archiveNotice = enabled ? "閘道器會在對話閒置 \(days) 天後自動封存。" : "已關閉自動封存。"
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
