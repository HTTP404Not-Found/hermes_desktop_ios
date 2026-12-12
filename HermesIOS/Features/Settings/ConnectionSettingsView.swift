import SwiftUI
import UIKit

/// The connection screen — the desktop's "Gateways" page.
///
/// A phone can only be the client of a Hermes backend, so the desktop's four
/// gateway modes collapse to one: the address and key the phone dials, and the
/// LAN address the backend reports for other devices on the same network.
struct ConnectionSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var store

    @State private var connection = ConnectionSettingsStore()
    @State private var serverURL = ""
    @State private var apiKey = ""
    @State private var showKey = false
    @State private var isConnecting = false
    @State private var isEditingServer = false
    @State private var gatewaySheet: GatewaySheet?
    @State private var pendingGatewayDelete: GatewayConnection?

    private var registry: GatewayConnectionRegistry { .shared }

    var body: some View {
        List {
            accountSection
            gatewaySection
            serverSection
            webAccessSection
            updateSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("連線")
        .task {
            registry.load(settings: settings)
            serverURL = settings.serverURL
            apiKey = settings.apiKey
            await connection.configure(with: settings)
            await connection.load()
        }
        .refreshable {
            await connection.load()
            await connection.checkForUpdate()
        }
        .sheet(item: $gatewaySheet) { sheet in
            GatewayEditorSheet(
                editing: sheet.editing,
                onCancel: { gatewaySheet = nil },
                onSave: { name, url, key in
                    await saveGateway(sheet: sheet, name: name, url: url, key: key)
                }
            )
        }
        .alert(
            pendingGatewayDelete.map { "刪除閘道器「\($0.name)」？" } ?? "",
            isPresented: .init(
                get: { pendingGatewayDelete != nil },
                set: { if !$0 { pendingGatewayDelete = nil } }
            )
        ) {
            Button("刪除", role: .destructive) {
                if let pending = pendingGatewayDelete {
                    registry.remove(id: pending.id)
                }
                pendingGatewayDelete = nil
            }
            Button("取消", role: .cancel) { pendingGatewayDelete = nil }
        } message: {
            Text("只會從這台裝置的清單移除；下面「伺服器」目前的連線不受影響。")
        }
    }

    // MARK: - Account

    /// Who this device is signed in as. A gated gateway hands out no static
    /// token, so the session itself is the credential and it needs a way out.
    private var accountSection: some View {
        Section {
            if store.auth.isSignedIn {
                HStack(spacing: 10) {
                    Text("登入身分")
                        .font(Typo.body)
                    Spacer(minLength: 8)
                    Text(signedInLabel)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }

                Button(role: .destructive) {
                    Task { await store.signOutSession() }
                } label: {
                    Label("登出", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(Typo.body)
                }
            } else {
                HStack(spacing: 10) {
                    Text("登入狀態")
                        .font(Typo.body)
                    Spacer(minLength: 8)
                    Text(store.connection.needsSignIn ? "需要登入" : "未登入")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }

                if store.connection.needsSignIn {
                    Button {
                        Task { await store.configure(with: settings) }
                    } label: {
                        Label("前往登入", systemImage: "person.badge.key.fill")
                            .font(Typo.body)
                    }
                }
            }

            // A refusal used to be invisible: the app only said "需要登入" and
            // the credential silently disappeared. Showing what is stored and
            // what the gateway answered makes the next report answerable.
            if store.auth.isSignedIn {
                HStack(spacing: 10) {
                    Text("憑證到期")
                        .font(Typo.body)
                    Spacer(minLength: 8)
                    Text(expiryLabel)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
                HStack(spacing: 10) {
                    Text("儲存位置")
                        .font(Typo.body)
                    Spacer(minLength: 8)
                    Text(KeychainStore.shared.isUsingFallback ? "受保護檔案" : "金鑰圈")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            if let failure = store.auth.lastFailureDetail, !failure.isEmpty {
                Text(failure)
                    .font(Typo.caption)
                    .foregroundStyle(Palette.danger)
                    .lineLimit(4)
            }
        } header: {
            SettingsSectionLabel(title: "帳號")
        } footer: {
            Text("登入憑證只留在這台裝置：金鑰圈，或金鑰圈不可用時的受保護檔案。登出會一併清除。")
        }
    }

    private var signedInLabel: String {
        if let tokens = store.auth.tokens {
            if let provider = tokens.provider, let user = tokens.userID {
                return "\(provider) · \(user)"
            }
            return tokens.provider ?? tokens.userID ?? "已登入"
        }
        return "已登入"
    }

    /// A gateway may hand out a token with no stated expiry, so "no expiry" is
    /// a real answer here, not a missing one.
    private var expiryLabel: String {
        guard let expires = store.auth.tokens?.expiresAt else { return "伺服器未提供" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: expires))
    }

    // MARK: - Gateways

    /// The desktop's connection switcher, reduced to what a phone can hold:
    /// a saved list of gateways on this device. Tapping one writes its
    /// address and key into the server section below and reconnects; keys
    /// live in the Keychain under per-connection accounts.
    private var gatewaySection: some View {
        Section {
            if registry.connections.isEmpty {
                Text("尚未儲存閘道器。新增後可以在多組閘道器之間切換。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(registry.connections) { connection in
                    Button {
                        Task { await applyAndReconnect(connection) }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(connection.name)
                                    .font(Typo.body)
                                Text(connection.serverURL)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            if connection.keyAccount != nil {
                                Image(systemName: "key.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            if registry.activeID == connection.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Primitive.greenDeep)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            pendingGatewayDelete = connection
                        } label: {
                            Label("刪除", systemImage: "trash")
                        }
                        Button {
                            gatewaySheet = GatewaySheet(editing: connection)
                        } label: {
                            Label("編輯", systemImage: "pencil")
                        }
                        .tint(Primitive.blue)
                    }
                }
            }

            Button {
                gatewaySheet = GatewaySheet(editing: nil)
            } label: {
                Label("新增閘道器", systemImage: "plus.circle.fill")
                    .font(Typo.body)
            }
            .disabled(isConnecting)
        } header: {
            SettingsSectionLabel(title: "閘道器")
        } footer: {
            Text("多組閘道器存在這台裝置上。點一下切換——位址與金鑰會寫入下面的「伺服器」並重新連線；金鑰各自存在金鑰圈，刪除閘道器會一併清除它的金鑰。")
        }
    }

    private func applyAndReconnect(_ gateway: GatewayConnection) async {
        isConnecting = true
        defer { isConnecting = false }
        guard registry.apply(gateway, settings: settings) else { return }
        await store.configure(with: settings)
        if store.connection.isConnected {
            settings.lastConnectedServer = settings.serverURL
        }
        serverURL = settings.serverURL
        apiKey = settings.apiKey
        await connection.load()
    }

    private func saveGateway(sheet: GatewaySheet, name: String, url: String, key: String) async {
        if let editing = sheet.editing {
            registry.update(id: editing.id, name: name, serverURL: url, apiKey: key)
            gatewaySheet = nil
            // Keep the live connection in step when the active entry changed.
            if registry.activeID == editing.id,
               let updated = registry.connection(id: editing.id) {
                await applyAndReconnect(updated)
            }
        } else {
            registry.add(name: name, serverURL: url, apiKey: key)
            gatewaySheet = nil
        }
    }

    // MARK: - Server

    private var serverSection: some View {
        Section {
            HStack(spacing: 10) {
                Text("伺服器位址")
                    .font(Typo.body)
                Spacer(minLength: 8)
                TextField("http://192.168.1.10:8080", text: $serverURL)
                    .font(Typo.field)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(isConnecting)
            }

            HStack(spacing: 10) {
                Text("API 金鑰")
                    .font(Typo.body)
                Spacer(minLength: 8)
                if showKey {
                    TextField("hermes-…", text: $apiKey)
                        .font(Typo.field)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("hermes-…", text: $apiKey)
                        .font(Typo.field)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Button {
                    showKey.toggle()
                } label: {
                    Image(systemName: showKey ? "eye.slash" : "eye")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.textTertiary)
                }
                .buttonStyle(.plain)
            }

            Button {
                Task { await reconnect() }
            } label: {
                HStack {
                    Text("重新連線")
                    Spacer()
                    if isConnecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }
            .disabled(isConnecting || serverURL.trimmingCharacters(in: .whitespaces).isEmpty)

            SettingsValueRow(
                title: "連線狀態",
                value: connectionLabel,
                systemImage: "bolt.horizontal.circle.fill",
                tint: connectionTint
            )

            // The HTTP connection and the chat socket are separate: a gateway
            // can answer every call and still refuse the upgrade, and the
            // chat screen needs the socket.
            SettingsValueRow(
                title: "即時連線",
                value: store.isSocketConnected ? "已連線" : "未連線",
                systemImage: store.isSocketConnected ? "dot.radiowaves.left.and.right" : "bolt.slash",
                tint: store.isSocketConnected ? Palette.live : Palette.textTertiary
            )
        } header: {
            SettingsSectionLabel(title: "伺服器")
        } footer: {
            Text("在 Mac 上執行 `hermes desktop` 或 `hermes serve`，把位址填在這裡。iPhone 需要與伺服器位於同一個網路。")
        }
    }

    // MARK: - Web access

    private var webAccessSection: some View {
        Section {
            if let lan = connection.webAccess?.lanAddress, !lan.isEmpty {
                SettingsValueRow(
                    title: "區網位址",
                    value: lanURL(lan),
                    systemImage: "wifi",
                    tint: Primitive.cyan
                )
                Button {
                    UIPasteboard.general.string = lanURL(lan)
                } label: {
                    Label("複製區網位址", systemImage: "doc.on.doc")
                        .font(Typo.body)
                }
            } else {
                Text("這台機器沒有回報可供其他裝置連線的位址。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Button {
                Task { await connection.applyWebAccessChange() }
            } label: {
                HStack {
                    Text(webAccessActionTitle)
                    Spacer()
                    if connection.isWorking {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(connection.isWorking)

            if let state = connection.webAccess?.resolvedState {
                SettingsValueRow(
                    title: "Web 存取",
                    value: webAccessLabel(state),
                    systemImage: "globe",
                    tint: Primitive.greenDeep
                )
            }
        } header: {
            SettingsSectionLabel(title: "區網存取")
        } footer: {
            Text("Web 存取由後端電腦提供，開啟後同一個網路裡的其他裝置也能開啟 Hermes 網頁版。改了設定之後，閘道器要重新啟動才會套用。")
        }
    }

    /// The one button the desktop shows: start, restart or stop, depending
    /// on whether the saved config and what the gateway serves agree.
    private var webAccessActionTitle: String {
        switch connection.webAccessPhase {
        case .off:
            return "開啟 Web 存取"
        case .pendingOff, .pendingOn:
            return "重新啟動閘道"
        case .serving, .unavailable:
            return "關閉 Web 存取"
        }
    }

    // MARK: - Update

    private var updateSection: some View {
        Section {
            if let update = connection.update {
                SettingsDetailRow(key: "目前版本", value: update.currentVersion ?? "未知")
                SettingsDetailRow(key: "安裝方式", value: installMethodLabel(update.installMethod))
                if let behind = update.behind {
                    SettingsDetailRow(key: "落後", value: behind == 0 ? "已是最新" : "\(behind) 個提交")
                }
                if let message = update.message, !message.isEmpty {
                    Text(message)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
            } else {
                Text(connection.isCheckingUpdate ? "檢查中…" : "尚未檢查。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Button {
                Task { await connection.checkForUpdate() }
            } label: {
                HStack {
                    Text("檢查更新")
                    Spacer()
                    if connection.isCheckingUpdate {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(connection.isCheckingUpdate)
        } header: {
            SettingsSectionLabel(title: "後端更新")
        } footer: {
            Text("遠端機器的更新管理是桌面版的功能；這裡只查閱後端自己的版本狀態。")
        }
    }

    // MARK: - Actions

    private func reconnect() async {
        isConnecting = true
        defer { isConnecting = false }
        settings.serverURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        await store.configure(with: settings)
        if store.connection.isConnected {
            settings.lastConnectedServer = settings.serverURL
        }
        registry.syncActive(with: settings)
        await connection.load()
    }

    private func lanURL(_ address: String) -> String {
        let host = address.contains(":") ? address : "\(address):\(connection.webAccess?.port ?? 8080)"
        return "http://\(host)"
    }

    private var connectionLabel: String {
        switch store.connection {
        case .unconfigured: return "尚未設定"
        case .connecting: return "連線中"
        case .connected: return "已連線"
        case .needsSignIn: return "需要登入"
        case .failed(let message): return message
        }
    }

    private var connectionTint: Color {
        switch store.connection {
        case .unconfigured: return Palette.textTertiary
        case .connecting: return Primitive.blue
        case .connected: return Primitive.greenDeep
        case .needsSignIn: return Palette.badgeAmber
        case .failed: return Palette.danger
        }
    }

    private func webAccessLabel(_ state: String) -> String {
        switch state {
        case "serving": return "服務中"
        case "starting": return "啟動中"
        case "stopped": return "已停止"
        case "off": return "已關閉"
        case "unavailable": return "無法使用"
        default: return state
        }
    }

    private func installMethodLabel(_ method: String?) -> String {
        switch method {
        case .some("git"): return "Git 原始碼"
        case .some("docker"): return "Docker"
        case .some("nix"), .some("nixos"): return "Nix"
        case .some("apt"): return "APT"
        case .some("desktop-app"): return "桌面應用程式"
        case .some("managed-runtime"): return "外部管理的執行環境"
        case .some(let other): return other
        case .none: return "未知"
        }
    }
}

/// Which gateway the add/edit sheet is working on.
private struct GatewaySheet: Identifiable {
    var editing: GatewayConnection?
    var id: String { editing?.id ?? "new" }
}

/// Add/edit form for one saved gateway. The key is optional: a gateway on the
/// same machine needs none, and a keyless entry simply applies an empty key.
private struct GatewayEditorSheet: View {
    let editing: GatewayConnection?
    let onCancel: () -> Void
    let onSave: (_ name: String, _ serverURL: String, _ apiKey: String) async -> Void

    @State private var name = ""
    @State private var serverURL = ""
    @State private var apiKey = ""
    @State private var showKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名稱", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("伺服器位址", text: $serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        if showKey {
                            TextField("API 金鑰（選填）", text: $apiKey)
                        } else {
                            SecureField("API 金鑰（選填）", text: $apiKey)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    SettingsSectionLabel(title: "閘道器")
                } footer: {
                    Text("金鑰只存這台裝置的金鑰圈；留空代表不用金鑰連線。")
                }
            }
            .navigationTitle(editing == nil ? "新增閘道器" : "編輯閘道器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        Task { await onSave(name, serverURL, apiKey) }
                    }
                    .disabled(serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                guard let editing else { return }
                name = editing.name
                serverURL = editing.serverURL
                apiKey = editing.keyAccount.flatMap { KeychainStore.shared.get($0) } ?? ""
            }
        }
    }
}
