import SwiftUI
import UIKit

/// The provider screen — the desktop's "Providers" page.
///
/// Three kinds of provider live here: the accounts that sign in with OAuth,
/// the API keys stored as environment credentials, and the OpenAI-compatible
/// endpoints the user hosts themselves. The local-model page is deliberately
/// absent: a phone cannot host a language model.
struct ProviderSettingsView: View {
    @Environment(AppSettings.self) private var settings

    @State private var providers = ProviderSettingsStore()
    @State private var query = ""
    @State private var signingIn: OAuthProviderInfo?
    @State private var editingKey: EnvEntry?
    @State private var revealed: RevealedKey?
    @State private var endpointEditor: EndpointEditor?
    @State private var pendingDisconnect: OAuthProviderInfo?

    private struct RevealedKey: Identifiable {
        let id: String
        let key: String
        let value: String
    }

    private struct EndpointEditor: Identifiable {
        let id = UUID()
        let endpoint: SettingsCustomEndpoint?
    }

    var body: some View {
        List {
            accountsSection
            keysSection
            toolKeysSection
            endpointsSection
            localModelsSection
            if let notice = providers.notice {
                Section {
                    InlineBanner(kind: .success, title: notice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let errorMessage = providers.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("供應商")
        .overlay {
            if providers.oauthProviders.isEmpty && providers.envEntries.isEmpty && !providers.isLoading {
                EmptyStateView(
                    systemImage: "person.badge.key",
                    title: "沒有可設定的供應商",
                    message: "這個後端沒有回報任何 OAuth 供應商或 API 金鑰。"
                )
            }
        }
        .searchable(text: $query, prompt: "搜尋供應商或金鑰")
        .task {
            await providers.configure(with: settings)
            await providers.load()
            await providers.loadEndpoints()
        }
        .refreshable {
            await providers.load()
            await providers.loadEndpoints()
        }
        .sheet(item: $signingIn) { provider in
            OAuthSignInSheet(provider: provider)
        }
        .sheet(item: $editingKey) { entry in
            EnvVarEditorSheet(
                entry: entry,
                onSave: { key, value in await providers.setEnvVar(key: key, value: value) },
                onDelete: { key in await providers.deleteEnvVar(key: key) }
            )
        }
        .sheet(item: $revealed) { revealed in
            RevealedKeySheet(key: revealed.key, value: revealed.value)
        }
        .sheet(item: $endpointEditor) { editor in
            CustomEndpointSheet(endpoint: editor.endpoint) { update in
                await providers.saveEndpoint(update)
            } validate: { update in
                await providers.validateEndpoint(update)
            }
        }
        .confirmationDialog(
            "確定要中斷連線？",
            isPresented: Binding(
                get: { pendingDisconnect != nil },
                set: { if !$0 { pendingDisconnect = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let provider = pendingDisconnect {
                Button("中斷連線", role: .destructive) {
                    Task { await providers.disconnect(providerID: provider.id) }
                }
                Button("取消", role: .cancel) { pendingDisconnect = nil }
            }
        } message: {
            Text("這個供應商已儲存的憑證會從後端移除。")
        }
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        Section {
            if providers.oauthProviders.isEmpty && providers.isLoading {
                ProgressView().controlSize(.small)
            } else if filteredProviders.isEmpty {
                Text("這個後端沒有回報任何可用 OAuth 的供應商。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(filteredProviders) { provider in
                    accountRow(provider)
                }
            }
        } header: {
            SettingsSectionLabel(title: "帳號登入")
        } footer: {
            Text("以 OAuth 連接的帳號可以取代 API 金鑰，直接使用供應商的模型。")
        }
    }

    private func accountRow(_ provider: OAuthProviderInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(provider.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if provider.isSignedIn {
                    StatusChip(text: "已連線", kind: .running)
                }
                Spacer(minLength: 0)
            }
            if let subtitle = provider.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            HStack(spacing: 14) {
                if provider.isSignedIn {
                    Button(provider.signOutLabel ?? "中斷連線") {
                        pendingDisconnect = provider
                    }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.danger)
                } else {
                    Button(provider.signInLabel ?? "登入") {
                        signingIn = provider
                    }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
                }
                if let url = provider.docsUrl, !url.isEmpty, let parsed = URL(string: url) {
                    Link("說明文件", destination: parsed)
                        .font(Typo.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var filteredProviders: [OAuthProviderInfo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return providers.oauthProviders }
        return providers.oauthProviders.filter {
            $0.displayName.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
        }
    }

    // MARK: - API keys

    private var keysSection: some View {
        Section {
            if providerKeys.isEmpty {
                Text("沒有可設定的供應商金鑰。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(providerKeys) { entry in
                    keyRow(entry)
                }
            }
        } header: {
            SettingsSectionLabel(title: "API 金鑰")
        } footer: {
            Text("金鑰存放在後端，透過 API 金鑰標頭送出；手機端不會快取它們。")
        }
    }

    private var toolKeysSection: some View {
        Section {
            if toolKeys.isEmpty {
                Text("沒有需要設定的工具金鑰。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(toolKeys) { entry in
                    keyRow(entry)
                }
            }
        } header: {
            SettingsSectionLabel(title: "工具金鑰")
        }
    }

    private func keyRow(_ entry: EnvEntry) -> some View {
        Button {
            editingKey = entry
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.displayName)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text(entry.key)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textTertiary)
                }
                Spacer(minLength: 8)
                if entry.isSet {
                    StatusChip(text: "已設定", kind: .running)
                } else {
                    StatusChip(text: "未設定", kind: .empty)
                }
            }
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing) {
            if entry.isSet {
                Button(role: .destructive) {
                    Task { await providers.deleteEnvVar(key: entry.key) }
                } label: {
                    Label("刪除", systemImage: "trash")
                }
            }
            Button {
                Task {
                    if let value = await providers.revealEnvVar(key: entry.key) {
                        revealed = RevealedKey(id: entry.key, key: entry.key, value: value)
                    }
                }
            } label: {
                Label("顯示", systemImage: "eye")
            }
            .tint(Primitive.blue)
        }
    }

    private var providerKeys: [EnvEntry] {
        filteredEntries.filter { $0.category != "tool" && $0.category != "messaging" }
    }

    private var toolKeys: [EnvEntry] {
        filteredEntries.filter { $0.category == "tool" }
    }

    private var filteredEntries: [EnvEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return providers.envEntries }
        return providers.envEntries.filter {
            $0.key.localizedCaseInsensitiveContains(trimmed)
                || $0.displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    // MARK: - Custom endpoints

    private var endpointsSection: some View {
        Section {
            if let endpoints = providers.endpoints?.endpoints, !endpoints.isEmpty {
                ForEach(endpoints) { endpoint in
                    endpointRow(endpoint)
                }
            } else {
                Text("尚未設定自訂端點。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Button {
                endpointEditor = EndpointEditor(endpoint: nil)
            } label: {
                Label("新增端點", systemImage: "plus.circle.fill")
                    .font(Typo.body)
            }
        } header: {
            SettingsSectionLabel(title: "自訂端點")
        } footer: {
            Text("指向自己架的 OpenAI 相容端點，例如區網裡的 Ollama。")
        }
    }

    private func endpointRow(_ endpoint: SettingsCustomEndpoint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(endpoint.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if endpoint.isCurrent == true {
                    StatusChip(text: "使用中", kind: .running)
                }
                if endpoint.hasApiKey == true {
                    StatusChip(text: "已設定金鑰", kind: .defaultChip)
                }
                Spacer(minLength: 0)
            }
            Text(endpoint.baseUrl ?? "")
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 14) {
                if endpoint.isCurrent != true {
                    Button("使用") {
                        Task { await providers.activateEndpoint(id: endpoint.id) }
                    }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
                }
                Button("編輯") {
                    endpointEditor = EndpointEditor(endpoint: endpoint)
                }
                .font(Typo.caption)
                .buttonStyle(.plain)
                .foregroundStyle(Primitive.blue)
                if endpoint.source != "direct-config" {
                    Button("刪除", role: .destructive) {
                        Task { await providers.deleteEndpoint(id: endpoint.id) }
                    }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Local models

    private var localModelsSection: some View {
        Section {
            InlineBanner(
                kind: .info,
                title: "本機模型不適用於 iPhone",
                message: "在本機執行模型需要桌面版的執行環境；iPhone 透過後端使用雲端模型。"
            )
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            SettingsSectionLabel(title: "本機模型")
        }
    }
}

// MARK: - Env var editor

/// One stored credential: its value, and the actions on it.
struct EnvVarEditorSheet: View {
    let entry: EnvEntry
    var onSave: (String, String) async -> Bool
    var onDelete: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss

    @State private var value = ""
    @State private var isSaving = false
    @State private var isDeleting = false
    @State private var errorMessage: String?
    @State private var showKey = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        SecureField("貼上金鑰", text: $value)
                            .font(Typo.field)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                    if let description = entry.info.description, !description.isEmpty {
                        Text(description)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                } header: {
                    SettingsSectionLabel(title: entry.key)
                } footer: {
                    Text("這個金鑰會存放在後端，並在每次呼叫時從那裡讀取。")
                }

                if let errorMessage {
                    Section {
                        InlineBanner(kind: .error, title: "無法儲存", message: errorMessage)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }

                if entry.isSet {
                    Section {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            HStack {
                                Text("刪除這個金鑰")
                                Spacer()
                                if isDeleting {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                        .disabled(isDeleting)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(entry.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") {
                        Task { await save() }
                    }
                    .disabled(isSaving || value.isEmpty)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .confirmationDialog("確定要刪除？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    Task { await remove() }
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let saved = await onSave(entry.key, value.trimmingCharacters(in: .whitespacesAndNewlines))
        if saved {
            dismiss()
        } else {
            errorMessage = "後端拒絕了這次寫入。"
        }
    }

    private func remove() async {
        isDeleting = true
        defer { isDeleting = false }
        let removed = await onDelete(entry.key)
        if removed {
            dismiss()
        } else {
            errorMessage = "無法刪除這個金鑰。"
        }
    }
}

// MARK: - Revealed key

/// A credential the user asked to see.
struct RevealedKeySheet: View {
    let key: String
    let value: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(value)
                        .font(Typo.mono)
                        .foregroundStyle(Palette.textPrimary)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = value
                    } label: {
                        Label("複製", systemImage: "doc.on.doc")
                            .font(Typo.body)
                    }
                } header: {
                    SettingsSectionLabel(title: key)
                } footer: {
                    Text("關閉這個畫面後這裡就不會再顯示這個值。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("金鑰")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Custom endpoint editor

/// One OpenAI-compatible endpoint: its address, its model and the models the
/// address answers with.
struct CustomEndpointSheet: View {
    let endpoint: SettingsCustomEndpoint?
    var onSave: (SettingsCustomEndpointUpdate) async -> Bool
    var validate: (SettingsCustomEndpointUpdate) async -> SettingsCustomEndpointValidation?

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var baseUrl = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var discoveredModels: [String] = []
    @State private var validation: SettingsCustomEndpointValidation?
    @State private var isValidating = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("名稱", text: $name)
                        .font(Typo.field)
                    TextField("https://…", text: $baseUrl)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("模型", text: $model)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API 金鑰（選填）", text: $apiKey)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    SettingsSectionLabel(title: "端點")
                }

                Section {
                    Button {
                        Task { await runValidation() }
                    } label: {
                        HStack {
                            Text("測試連線並取得模型清單")
                            Spacer()
                            if isValidating {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(isValidating || baseUrl.isEmpty)

                    if let validation {
                        SettingsDetailRow(
                            key: "結果",
                            value: validation.ok == true ? "連線成功" : (validation.message ?? "無法連線")
                        )
                        if let resolved = validation.resolvedBaseUrl {
                            SettingsDetailRow(key: "實際位址", value: resolved, mono: true)
                        }
                        if !discoveredModels.isEmpty {
                            ForEach(discoveredModels, id: \.self) { discovered in
                                Button {
                                    model = discovered
                                } label: {
                                    HStack {
                                        Text(discovered)
                                            .font(Typo.body)
                                        Spacer()
                                        if model == discovered {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(Primitive.blue)
                                        }
                                    }
                                }
                            }
                        }
                    }
                } header: {
                    SettingsSectionLabel(title: "模型探索")
                } footer: {
                    Text("探索會實際連線到這個位址並讀取它的 /v1/models。")
                }

                if let errorMessage {
                    Section {
                        InlineBanner(kind: .error, title: "無法儲存", message: errorMessage)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(endpoint == nil ? "新增端點" : "編輯端點")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") {
                        Task { await save() }
                    }
                    .disabled(isSaving || name.isEmpty || baseUrl.isEmpty)
                }
            }
            .onAppear {
                name = endpoint?.name ?? ""
                baseUrl = endpoint?.baseUrl ?? ""
                model = endpoint?.model ?? ""
            }
        }
    }

    private var update: SettingsCustomEndpointUpdate {
        SettingsCustomEndpointUpdate(
            id: endpoint?.id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            baseUrl: baseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            apiKey: apiKey.isEmpty ? nil : apiKey,
            apiMode: endpoint?.apiMode,
            models: discoveredModels.isEmpty ? nil : discoveredModels,
            makeDefault: endpoint?.isCurrent
        )
    }

    private func runValidation() async {
        isValidating = true
        errorMessage = nil
        defer { isValidating = false }
        guard let result = await validate(update) else {
            errorMessage = "這個端點無法連線。"
            return
        }
        validation = result
        discoveredModels = result.models ?? []
        if model.isEmpty, let first = discoveredModels.first {
            model = first
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let saved = await onSave(update)
        if saved {
            dismiss()
        } else {
            errorMessage = "後端拒絕了這次寫入。"
        }
    }
}
