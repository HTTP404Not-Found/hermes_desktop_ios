import SwiftUI

// MARK: - Connection actions

/// The connector's verbs, as a bottom sheet.
///
/// The desktop puts them behind a kebab menu on the card. A phone puts them
/// in a sheet, so every verb is reachable without a long press.
struct ConnectorActionSheet: View {

    var card: ConnectorCard
    var store: ConnectorStore
    var onDismiss: () -> Void

    @State private var renameTarget: ConnectorAccount?
    @State private var renameDraft = ""
    @State private var pluginStore = PluginStore()

    @Environment(AppSettings.self) private var settings

    private var current: ConnectorCard { store.card(id: card.id) ?? card }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("類型", value: current.kind.label)
                    LabeledContent("狀態", value: current.state.label)
                    if let fact = current.fact {
                        LabeledContent("工具", value: fact)
                    }
                    if let reason = current.statusReason, !reason.isEmpty {
                        LabeledContent("原因", value: reason)
                    }
                    if let plugin = current.pluginName, !plugin.isEmpty {
                        LabeledContent("外掛", value: plugin)
                    }
                } header: {
                    Text("連接器")
                }

                if let verb = current.verb {
                    Section {
                        Button {
                            Task { await store.runVerb(current) }
                        } label: {
                            Label(verb.label, systemImage: verb.systemImage)
                        }
                        .disabled(store.busyIDs.contains(current.id))
                    }
                }

                if current.residency == .local {
                    Section {
                        Toggle(isOn: Binding(
                            get: { current.isEnabled },
                            set: { next in Task { await store.setLocalEnabled(current, enabled: next) } }
                        )) {
                            Label("啟用這個伺服器", systemImage: "power")
                        }

                        Button {
                            Task { await store.removeLocalServer(current) }
                        } label: {
                            Label("從這台裝置移除", systemImage: "trash")
                        }
                        .tint(Palette.danger)
                    } header: {
                        Text("本機伺服器")
                    } footer: {
                        Text("移除後，設定檔裡的這個伺服器也會一併刪除。")
                    }
                }

                if !current.accounts.isEmpty {
                    Section {
                        ForEach(current.accounts) { account in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(account.displayName)
                                        .font(Typo.body)
                                        .foregroundStyle(Palette.textPrimary)
                                    Spacer()
                                    Text(account.status)
                                        .font(Typo.meta)
                                        .foregroundStyle(Palette.textTertiary)
                                }
                                HStack(spacing: Metrics.space3) {
                                    Button("重新命名") {
                                        renameDraft = account.displayName
                                        renameTarget = account
                                    }
                                    .font(Typo.meta)
                                    Button("取消連結", role: .destructive) {
                                        Task { await store.disconnect(account) }
                                    }
                                    .font(Typo.meta)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("帳號")
                    } footer: {
                        Text("取消連結會移除這個帳號，重新連結時需要再登入一次。")
                    }
                }

                if let plugin = current.pluginName, !plugin.isEmpty {
                    Section {
                        NavigationLink {
                            PluginDetailView(pluginName: plugin, store: pluginStore)
                        } label: {
                            Label("開啟外掛 \(plugin)", systemImage: "puzzlepiece.extension")
                        }
                    } header: {
                        Text("來源")
                    }
                }

                if store.isLoadingLogs {
                    Section {
                        HStack(spacing: Metrics.space2) {
                            ProgressView().controlSize(.small)
                            Text("正在讀取記錄…").font(Typo.meta).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }

                if let logs = store.logs {
                    Section {
                        ForEach(Array(logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textSecondary)
                                .textSelection(.enabled)
                        }
                    } header: {
                        Text("記錄")
                    }
                }
            }
            .navigationTitle(current.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { onDismiss() }
                }
            }
            .alert("重新命名帳號", isPresented: renameBinding) {
                TextField("帳號名稱", text: $renameDraft)
                Button("取消", role: .cancel) { renameTarget = nil }
                Button("儲存") {
                    guard let account = renameTarget else { return }
                    renameTarget = nil
                    Task { await store.rename(account, to: renameDraft) }
                }
            }
            .task { await pluginStore.load(settings) }
        }
    }

    private var renameBinding: Binding<Bool> {
        Binding(
            get: { renameTarget != nil },
            set: { if !$0 { renameTarget = nil } }
        )
    }
}

// MARK: - Add a server

/// Add an MCP server to this device.
struct AddConnectorServerSheet: View {

    var store: ConnectorStore
    var onFinish: () -> Void

    @Environment(AppSettings.self) private var settings

    @State private var name = ""
    @State private var transport: Transport = .remote
    @State private var url = ""
    @State private var command = ""
    @State private var args = ""
    @State private var auth: Auth = .none
    @State private var isSaving = false
    @State private var errorMessage: String?

    enum Transport: String, CaseIterable, Identifiable {
        case remote
        case local

        var id: String { rawValue }

        var title: String {
            switch self {
            case .remote: return "遠端網址"
            case .local: return "本機指令"
            }
        }
    }

    enum Auth: String, CaseIterable, Identifiable {
        case none
        case oauth

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: return "不需要驗證"
            case .oauth: return "OAuth"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("傳輸方式", selection: $transport) {
                        ForEach(Transport.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("名稱", text: $name)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("伺服器")
                }

                Section {
                    if transport == .remote {
                        TextField("網址", text: $url)
                            .font(Typo.field)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        Picker("驗證方式", selection: $auth) {
                            ForEach(Auth.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                    } else {
                        TextField("指令", text: $command)
                            .font(Typo.field)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        TextField("參數（以空白分隔）", text: $args)
                            .font(Typo.field)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("連線資訊")
                } footer: {
                    Text("設定會寫回這台機器上的 Hermes gateway，不是寫在 iPhone 上。")
                }

                if let errorMessage {
                    Section {
                        InlineBanner(kind: .error, title: "無法加入伺服器", message: errorMessage)
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .navigationTitle("加入伺服器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { onFinish() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("加入") { Task { await save() } }
                        .disabled(!isValid || isSaving)
                }
            }
        }
    }

    private var isValid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if transport == .remote {
            return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let argumentList = args
            .split(whereSeparator: { $0 == " " || $0 == "\n" })
            .map(String.init)

        let saved = await store.addLocalServer(
            name: trimmedName,
            url: transport == .remote ? trimmedURL : nil,
            command: transport == .local ? trimmedCommand : nil,
            args: transport == .local ? argumentList : [],
            auth: transport == .remote && auth == .oauth ? "oauth" : nil
        )
        if saved {
            onFinish()
        } else {
            errorMessage = store.errorMessage ?? "gateway 拒絕了這個伺服器。"
        }
    }
}
