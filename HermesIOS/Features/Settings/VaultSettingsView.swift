import Foundation
import SwiftUI

// MARK: - Store

/// The credential-vault page's state (G7).
///
/// The desktop's Settings → Credential Vault panel (apps/desktop/src/app/
/// settings/vault-settings.tsx) drives the gateway's vault methods over its
/// socket; the phone rides the same JSON-RPC door the marketplace screens
/// use (MarketplaceGateway), because the vault has no REST twin
/// (tui_gateway/methods_vault.py: vault.list / vault.sources / vault.source.set
/// / vault.unlock / vault.lock / vault.add / vault.remove).
///
/// Secrets only ever travel inward: `vault.add` takes the payload, and no
/// response ever carries one back. The master password for an unlock lives in
/// the sheet's state and is consumed by the request, the way the desktop keeps
/// it out of the query cache.
@MainActor
@Observable
final class VaultSettingsStore {
    /// The saved items, in the gateway's order.
    private(set) var items: [VaultItemMeta] = []
    /// The login sources the backend reports.
    private(set) var sources: [VaultSourceMeta] = []
    /// A read is in flight.
    private(set) var isLoading = false
    /// A write is in flight, so rows and toggles show the busy state.
    private(set) var isBusy = false
    /// The last failure, shown as a banner.
    private(set) var errorMessage: String?

    /// Point the shared gateway at the server the app is connected to.
    func configure(_ settings: AppSettings) async {
        await MarketplaceGateway.shared.configure(
            baseURL: settings.normalizedServerURL,
            token: settings.apiKey
        )
    }

    /// Read the items and the sources together; the page shows both.
    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list: VaultListResult = try await MarketplaceGateway.shared.call(
                "vault.list", [:], as: VaultListResult.self
            )
            let sourcePage: VaultSourcesResult = try await MarketplaceGateway.shared.call(
                "vault.sources", [:], as: VaultSourcesResult.self
            )
            items = list.items
            sources = sourcePage.sources
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
        }
    }

    /// Add one item. The secret payload goes straight into the encrypted
    /// store; only its metadata comes back (the gateway scrubs secret values
    /// out of error text before it answers).
    func add(kind: String, label: String, origin: String, secret: [String: String]) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            var params: [String: HermesValue] = [
                "kind": .string(kind),
                "label": .string(label),
            ]
            let trimmedOrigin = origin.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedOrigin.isEmpty {
                params["origin"] = .string(trimmedOrigin)
            }
            params["secret"] = .object(secret.mapValues { .string($0) })
            let _: VaultAddResult = try await MarketplaceGateway.shared.call("vault.add", params, as: VaultAddResult.self)
            await load()
            return true
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
            return false
        }
    }

    /// Remove one item by id (the desktop's delete, behind a confirmation).
    func remove(_ item: VaultItemMeta) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            let result: VaultRemoveResult = try await MarketplaceGateway.shared.call(
                "vault.remove", ["id": .string(item.id)], as: VaultRemoveResult.self
            )
            if result.removed {
                items.removeAll { $0.id == item.id }
            }
            return result.removed
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
            return false
        }
    }

    /// Enable or disable an external manager (vault.source.set); disabling
    /// locks it on the backend.
    func setSourceEnabled(_ source: VaultSourceMeta, enabled: Bool) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let _: VaultSourceSetResult = try await MarketplaceGateway.shared.call(
                "vault.source.set",
                ["name": .string(source.name), "enabled": .bool(enabled)],
                as: VaultSourceSetResult.self
            )
            await load()
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
        }
    }

    /// Unlock a manager with the master password typed in the sheet. The
    /// password is consumed by the backend's CLI channel and never stored.
    func unlock(name: String, password: String) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            let _: VaultUnlockResult = try await MarketplaceGateway.shared.call(
                "vault.unlock",
                ["name": .string(name), "password": .string(password)],
                as: VaultUnlockResult.self
            )
            await load()
            return true
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
            return false
        }
    }

    /// Lock a manager back up (vault.lock with a name).
    func lock(_ source: VaultSourceMeta) async {
        isBusy = true
        defer { isBusy = false }
        do {
            let _: VaultLockResult = try await MarketplaceGateway.shared.call(
                "vault.lock", ["name": .string(source.name)], as: VaultLockResult.self
            )
            await load()
        } catch {
            errorMessage = MarketplaceRPC.describe(error, feature: "憑證保險庫")
        }
    }

    /// The display name a source row or item badge shows for a backend name.
    func backendTitle(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "" }
        if name == "local" { return "Hermes 保險庫" }
        return sources.first { $0.name == name }?.displayName ?? name
    }
}

// MARK: - The page

/// The credential-vault settings page (G7): the saved items, the login
/// sources, and the two ways in — add an item, unlock a manager.
struct VaultSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @State private var store = VaultSettingsStore()
    @State private var showAdd = false
    @State private var detailTarget: VaultItemMeta?
    @State private var unlockTarget: VaultSourceMeta?
    @State private var deleteTarget: VaultItemMeta?

    /// One item kind with its display title.
    private struct KindSection: Identifiable {
        let id: String
        let title: String
    }

    /// The kinds in the desktop's order (VAULT_KINDS in vault-settings.tsx).
    private static let kindSections: [KindSection] = [
        KindSection(id: "login", title: "登入"),
        KindSection(id: "payment", title: "付款"),
        KindSection(id: "address", title: "地址"),
    ]

    var body: some View {
        List {
            if let errorMessage = store.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "無法讀取憑證保險庫", message: errorMessage)
                        .listRowSeparator(.hidden)
                }
            }
            if store.isLoading && store.items.isEmpty && store.sources.isEmpty {
                Section {
                    ProgressView("正在載入…")
                        .frame(maxWidth: .infinity)
                        .listRowSeparator(.hidden)
                }
            } else {
                itemSections
                sourceSection
                Section {
                    Button {
                        showAdd = true
                    } label: {
                        Label("新增憑證", systemImage: "plus.circle.fill")
                            .font(Typo.body)
                    }
                    .disabled(store.isBusy)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("憑證保險庫")
        .task {
            await store.configure(settings)
            await store.load()
        }
        .sheet(isPresented: $showAdd) {
            VaultAddSheet { kind, label, origin, secret in
                await store.add(kind: kind, label: label, origin: origin, secret: secret)
            }
        }
        .sheet(item: $detailTarget) { item in
            VaultDetailSheet(item: item, store: store)
        }
        .sheet(item: $unlockTarget) { source in
            VaultUnlockSheet(source: source) { password in
                await store.unlock(name: source.name, password: password)
            }
        }
        .confirmationDialog(
            "永久刪除「\(deleteTarget?.label ?? "")」？",
            isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )
        ) {
            Button("永久刪除", role: .destructive) {
                let target = deleteTarget
                deleteTarget = nil
                if let target {
                    Task { _ = await store.remove(target) }
                }
            }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("刪除後無法復原；密碼與卡號只在保險庫裡，刪除即消失。")
        }
    }

    // MARK: Items

    @ViewBuilder
    private var itemSections: some View {
        let sections = Self.kindSections.filter { section in
            store.items.contains { item in item.kind == section.id }
        }
        let knownKinds = Set(Self.kindSections.map { $0.id })
        let unknownKinds = Set(store.items.map { $0.kind }).subtracting(knownKinds)
        if store.items.isEmpty {
            Section {
                EmptyStateView(
                    systemImage: "key.fill",
                    title: "還沒有保存任何憑證",
                    message: "網站登入、付款資訊與地址會加密保存在保險庫裡；代理需要時讀的是中繼資料，密鑰匙不會離開保險庫。"
                )
            } header: {
                SettingsSectionLabel(title: "保存項目")
            }
        } else {
            ForEach(sections) { section in
                Section {
                    ForEach(store.items.filter { item in item.kind == section.id }) { item in
                        row(item)
                    }
                } header: {
                    SettingsSectionLabel(title: section.title)
                }
            }
            if !unknownKinds.isEmpty {
                Section {
                    ForEach(store.items.filter { item in unknownKinds.contains(item.kind) }) { item in
                        row(item)
                    }
                } header: {
                    SettingsSectionLabel(title: "其他")
                }
            }
        }
    }

    private func row(_ item: VaultItemMeta) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.label)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if item.hasOtp == true {
                        Text("OTP")
                            .font(Typo.caption)
                            .foregroundStyle(Primitive.cyan)
                    }
                }
                Text(subtitle(for: item))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                detailTarget = item
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看中繼資料")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            detailTarget = item
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                deleteTarget = item
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    /// The row's second line: for a login the identifier (the metadata the
    /// agent may see), for the rest the origin.
    private func subtitle(for item: VaultItemMeta) -> String {
        var parts: [String] = []
        if item.kind == "login",
           let identifier = item.identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !identifier.isEmpty {
            parts.append(identifier)
        }
        if let origin = item.origin?.trimmingCharacters(in: .whitespacesAndNewlines), !origin.isEmpty {
            parts.append(origin)
        }
        let backend = store.backendTitle(item.backend)
        if !backend.isEmpty {
            parts.append(backend)
        }
        if parts.isEmpty { return "沒有中繼資料" }
        return parts.joined(separator: " · ")
    }

    // MARK: Sources

    private var sourceSection: some View {
        Section {
            if store.sources.isEmpty {
                Text(store.isLoading ? "正在載入…" : "後端沒有回報登入來源。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(store.sources) { source in
                    sourceRow(source)
                }
            }
        } header: {
            SettingsSectionLabel(title: "登入來源")
        } footer: {
            Text("內建保險庫永遠可用；外部密碼管理器要用主密碼解鎖，解鎖只在本次閘道器會話內有效，鎖定或停用即收回。")
        }
    }

    private func sourceRow(_ source: VaultSourceMeta) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(source.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(statusLine(for: source))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if source.needsUnlock {
                if source.enabled && !source.unlocked {
                    Button {
                        unlockTarget = source
                    } label: {
                        Text("解鎖")
                            .font(Typo.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
                } else if source.unlocked {
                    Button {
                        Task { await store.lock(source) }
                    } label: {
                        Text("鎖定")
                            .font(Typo.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.textTertiary)
                }
                Toggle("", isOn: Binding(
                    get: { source.enabled },
                    set: { newValue in
                        Task { await store.setSourceEnabled(source, enabled: newValue) }
                    }
                ))
                .labelsHidden()
                .disabled(!source.installed || store.isBusy)
            }
        }
        .padding(.vertical, 4)
    }

    private func statusLine(for source: VaultSourceMeta) -> String {
        if !source.needsUnlock {
            return "內建保險庫 · 永遠可用"
        }
        if !source.installed { return "未安裝" }
        if !source.enabled { return "未啟用" }
        return source.unlocked ? "已啟用 · 已解鎖" : "已啟用 · 已鎖定"
    }
}

// MARK: - Sheets

/// The add form. The secret fields depend on the kind; login also carries the
/// identifier metadata the gateway keeps visible by design.
private struct VaultAddSheet: View {
    let onAdd: (String, String, String, [String: String]) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var kind = "login"
    @State private var label = ""
    @State private var origin = ""
    @State private var identifierType = "email"
    @State private var identifier = ""
    @State private var password = ""
    @State private var otpSecret = ""
    @State private var cardNumber = ""
    @State private var cardName = ""
    @State private var expMonth = ""
    @State private var expYear = ""
    @State private var cvc = ""
    @State private var billingPostal = ""
    @State private var line1 = ""
    @State private var line2 = ""
    @State private var city = ""
    @State private var stateRegion = ""
    @State private var postalCode = ""
    @State private var country = ""
    @State private var failed = false
    @State private var isSaving = false

    private var canSave: Bool {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedLabel.isEmpty else { return false }
        if kind == "login" {
            // The gateway's own rules: origin, identifier and password.
            return !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !password.isEmpty
        }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("類型", selection: $kind) {
                        Text("登入").tag("login")
                        Text("付款").tag("payment")
                        Text("地址").tag("address")
                    }
                    .pickerStyle(.segmented)
                    TextField("名稱", text: $label)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("網址", text: $origin, prompt: Text("https://example.com"))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    SettingsSectionLabel(title: "基本資料")
                } footer: {
                    Text(kind == "login" ? "登入項目需要網址；識別符與密碼是必填。" : "付款與地址項目的必填欄位由後端檢查，缺了會在下面回報。")
                }

                if kind == "login" {
                    Section {
                        Picker("識別符類型", selection: $identifierType) {
                            Text("電子郵件").tag("email")
                            Text("電話").tag("phone")
                            Text("帳號").tag("username")
                        }
                        TextField("識別符", text: $identifier)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("密碼", text: $password)
                        SecureField("OTP 密鑰（選填）", text: $otpSecret)
                    } header: {
                        SettingsSectionLabel(title: "登入")
                    } footer: {
                        Text("識別符是中繼資料（代理看得到、也幫忙輸入）；只有密碼與 OTP 密鑰進加密負載。")
                    }
                } else if kind == "payment" {
                    Section {
                        TextField("卡號", text: $cardNumber)
                            .keyboardType(.numberPad)
                        TextField("持卡人姓名", text: $cardName)
                            .textInputAutocapitalization(.words)
                        HStack {
                            TextField("有效月份", text: $expMonth)
                                .keyboardType(.numberPad)
                            TextField("有效年份", text: $expYear)
                                .keyboardType(.numberPad)
                            TextField("安全碼", text: $cvc)
                                .keyboardType(.numberPad)
                        }
                        TextField("帳單郵遞區號", text: $billingPostal)
                    } header: {
                        SettingsSectionLabel(title: "付款")
                    } footer: {
                        Text("卡面欄位全部加密保存，不回傳、不進對話記錄。")
                    }
                } else {
                    Section {
                        TextField("地址行一", text: $line1)
                        TextField("地址行二（選填）", text: $line2)
                        TextField("城市", text: $city)
                        TextField("州省（選填）", text: $stateRegion)
                        TextField("郵遞區號", text: $postalCode)
                        TextField("國家", text: $country)
                    } header: {
                        SettingsSectionLabel(title: "地址")
                    } footer: {
                        Text("地址同樣加密保存；只有代理需要時才讀。")
                    }
                }

                if failed {
                    Section {
                        Text("儲存失敗——檢查欄位後重試；完整錯誤在頁面頂端的橫幅。")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.danger)
                    }
                }
            }
            .navigationTitle("新增憑證")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        Task {
                            isSaving = true
                            let ok = await onAdd(kind, label, origin, buildSecret())
                            isSaving = false
                            failed = !ok
                            if ok { dismiss() }
                        }
                    }
                    .disabled(!canSave || isSaving)
                }
            }
        }
    }

    /// The secret payload per kind — the same fields the desktop's dialog
    /// builds (buildSecret in vault-settings.tsx); the gateway validates and
    /// scrubs.
    private func buildSecret() -> [String: String] {
        func cleaned(_ value: String) -> String {
            value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        switch kind {
        case "payment":
            var secret: [String: String] = [:]
            let pairs: [(String, String)] = [
                ("card_number", cardNumber.replacingOccurrences(of: " ", with: "")),
                ("cardholder_name", cleaned(cardName)),
                ("exp_month", cleaned(expMonth)),
                ("exp_year", cleaned(expYear)),
                ("cvc", cleaned(cvc)),
                ("billing_postal_code", cleaned(billingPostal)),
            ]
            for (key, value) in pairs where !value.isEmpty {
                secret[key] = value
            }
            return secret
        case "address":
            var secret: [String: String] = [:]
            let pairs: [(String, String)] = [
                ("address_line1", cleaned(line1)),
                ("address_line2", cleaned(line2)),
                ("city", cleaned(city)),
                ("state", cleaned(stateRegion)),
                ("postal_code", cleaned(postalCode)),
                ("country", cleaned(country)),
            ]
            for (key, value) in pairs where !value.isEmpty {
                secret[key] = value
            }
            return secret
        default:
            var secret: [String: String] = [
                "identifier_type": identifierType,
                "identifier": cleaned(identifier),
                "password": password,
            ]
            let otp = cleaned(otpSecret)
            if !otp.isEmpty {
                secret["otp_secret"] = otp
            }
            return secret
        }
    }
}

/// The metadata-only detail: what the gateway is willing to say about one
/// item. The secret never comes back, so this is everything there is.
private struct VaultDetailSheet: View {
    let item: VaultItemMeta
    let store: VaultSettingsStore

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SettingsDetailRow(key: "名稱", value: item.label)
                    SettingsDetailRow(key: "類型", value: kindTitle)
                    if let origin = item.origin, !origin.isEmpty {
                        SettingsDetailRow(key: "網址", value: origin)
                    }
                    if item.kind == "login", let identifier = item.identifier, !identifier.isEmpty {
                        SettingsDetailRow(key: "識別符", value: identifier)
                    }
                    SettingsDetailRow(key: "建立時間", value: item.createdAt)
                    SettingsDetailRow(key: "儲存後端", value: store.backendTitle(item.backend))
                    SettingsDetailRow(key: "OTP", value: item.hasOtp == true ? "有" : "沒有")
                    SettingsDetailRow(key: "ID", value: item.id)
                } header: {
                    SettingsSectionLabel(title: "中繼資料")
                } footer: {
                    Text("密碼與卡號只存在加密保險庫裡，任何回應都不會帶回來；這裡是後端肯說的全部。")
                }
            }
            .navigationTitle("憑證詳情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var kindTitle: String {
        switch item.kind {
        case "login": return "登入"
        case "payment": return "付款"
        case "address": return "地址"
        default: return item.kind
        }
    }
}

/// The master-password dialog for one manager (the desktop's unlock dialog):
/// the password goes into the request and no further.
private struct VaultUnlockSheet: View {
    let source: VaultSourceMeta
    let onUnlock: (String) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var failed = false
    @State private var isUnlocking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("主密碼", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if failed {
                        Text("解鎖失敗——檢查主密碼後重試；完整錯誤在頁面頂端的橫幅。")
                            .font(Typo.caption)
                            .foregroundStyle(Palette.danger)
                    }
                } header: {
                    SettingsSectionLabel(title: "解鎖 \(source.displayName)")
                } footer: {
                    Text("主密碼由後端交給密碼管理器的命令列消費，不儲存、不進記錄；解鎖只在本次閘道器會話內有效。")
                }
            }
            .navigationTitle("解鎖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("解鎖") {
                        Task {
                            isUnlocking = true
                            let ok = await onUnlock(password)
                            isUnlocking = false
                            if ok {
                                dismiss()
                            } else {
                                failed = true
                                password = ""
                            }
                        }
                    }
                    .disabled(password.isEmpty || isUnlocking)
                }
            }
        }
    }
}
