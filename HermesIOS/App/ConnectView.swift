import SwiftUI

/// First-run screen: point the app at a Hermes backend and authenticate.
///
/// Two deployments look different here. A gateway on your own machine (or one
/// serving a deployment token) takes a token; a gateway exposed on the network
/// answers `auth_required: true` and only accepts a sign-in, so the screen
/// offers the browser login instead of a token field.
struct ConnectView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var store

    @State private var serverURL = ""
    @State private var apiKey = ""
    @State private var showKey = false
    @State private var isTesting = false
    @State private var isSigningIn = false
    @State private var loginError: String?
    @FocusState private var focused: Field?

    private enum Field { case server, key }

    private var needsSignIn: Bool {
        if case .needsSignIn = store.connection { return true }
        return false
    }

    private var signInHint: String? {
        if case .needsSignIn(let hint) = store.connection { return hint }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                header
                form
                if let error = store.lastError {
                    InlineBanner(kind: .error, title: "無法連線", message: error)
                }
                if let loginError {
                    InlineBanner(kind: .error, title: "登入沒有完成", message: loginError)
                }
                actions
                note
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, 34)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            serverURL = settings.serverURL
            apiKey = settings.apiKey
        }
    }

    // MARK: - Pieces

    private var header: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Primitive.blue, Primitive.violet],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 92, height: 92)
                    .shadow(color: Primitive.blue.opacity(0.35), radius: 20, x: 0, y: 10)
                Image(systemName: "sparkles")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 5) {
                Text("Hermes")
                    .screenTitle(Typo.displayXL)
                Text("連接你的 Hermes 伺服器，開始與代理協作")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.top, 24)
    }

    private var form: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: 16) {
                field(
                    title: "伺服器位址",
                    systemImage: "server.rack",
                    text: $serverURL,
                    placeholder: "https://hermes.example.com",
                    field: .server,
                    keyboard: .URL
                )

                if needsSignIn {
                    Divider().overlay(Palette.separator)
                    accountRow
                } else {
                    Divider().overlay(Palette.separator)
                    field(
                        title: "API 金鑰（需要時才填）",
                        systemImage: "key.horizontal.fill",
                        text: $apiKey,
                        placeholder: "留空表示伺服器不需要權杖",
                        field: .key,
                        keyboard: .asciiCapable,
                        isSecure: !showKey
                    )

                    Button {
                        showKey.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.system(size: 11, weight: .semibold))
                            Text(showKey ? "隱藏金鑰" : "顯示金鑰")
                                .font(Typo.micro)
                        }
                        .foregroundStyle(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    /// The signed-in identity, or what the gateway is asking for.
    private var accountRow: some View {
        HStack(spacing: 11) {
            IconTile(
                systemImage: store.auth.isSignedIn ? "person.crop.circle.badge.checkmark" : "lock.shield.fill",
                colors: [Primitive.blue, Primitive.violet],
                size: 34
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(store.auth.isSignedIn ? "已登入" : "需要登入")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text(signInHint ?? "這個伺服器用瀏覽器登入，登入後會自動回到 App。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if store.auth.isSignedIn {
                Button("登出") {
                    store.auth.signOut()
                    Task { await store.configure(with: settings) }
                }
                .font(Typo.micro)
                .foregroundStyle(Palette.textTertiary)
                .buttonStyle(.plain)
            }
        }
    }

    private func field(
        title: String,
        systemImage: String,
        text: Binding<String>,
        placeholder: String,
        field: Field,
        keyboard: UIKeyboardType,
        isSecure: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(Typo.caption)
                .foregroundStyle(Palette.textTertiary)

            HStack(spacing: 8) {
                if isSecure {
                    SecureField(placeholder, text: text)
                        .font(Typo.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(keyboard)
                        .focused($focused, equals: field)
                        .submitLabel(.next)
                        .onSubmit { self.focused = .key }
                } else {
                    TextField(placeholder, text: text)
                        .font(Typo.body)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(keyboard)
                        .focused($focused, equals: field)
                        .submitLabel(.next)
                        .onSubmit { self.focused = .key }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(Palette.sunken)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(
                        focused == field ? Primitive.blue.opacity(0.5) : Palette.separator,
                        lineWidth: focused == field ? 1.4 : Metrics.hairline
                    )
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            PrimaryButton(
                title: connectTitle,
                systemImage: needsSignIn ? "person.badge.key.fill" : "bolt.horizontal.circle.fill",
                isLoading: isTesting || isSigningIn,
                isEnabled: !serverURL.trimmingCharacters(in: .whitespaces).isEmpty
            ) {
                Task { needsSignIn ? await signIn() : await connect() }
            }

            if needsSignIn {
                SecondaryButton(title: "重新檢查伺服器", systemImage: "arrow.clockwise") {
                    Task { await connect() }
                }
            }
        }
    }

    private var connectTitle: String {
        if isSigningIn { return "登入中…" }
        if isTesting { return "連線中…" }
        return needsSignIn ? "登入 Hermes" : "連線"
    }

    private var note: some View {
        Text(needsSignIn
             ? "登入會在系統瀏覽器開啟伺服器的登入頁，完成後自動回到 App。憑證只留在這台裝置的金鑰圈。"
             : "在 Mac 上執行 `hermes desktop` 或 `hermes serve`，然後把位址填在這裡。對外的伺服器請改用登入。")
            .font(Typo.caption)
            .foregroundStyle(Palette.textTertiary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
    }

    // MARK: - Actions

    private func connect() async {
        focused = nil
        isTesting = true
        loginError = nil
        settings.serverURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        await store.configure(with: settings)
        isTesting = false
        if store.connection.isConnected {
            settings.lastConnectedServer = settings.serverURL
        }
    }

    private func signIn() async {
        focused = nil
        loginError = nil
        settings.serverURL = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = settings.normalizedServerURL else {
            loginError = "請先填入伺服器位址。"
            return
        }
        isSigningIn = true
        do {
            try await store.auth.signIn(baseURL: baseURL)
            await store.completeSignIn(with: settings)
            if store.connection.isConnected {
                settings.lastConnectedServer = settings.serverURL
            }
        } catch {
            loginError = HermesStore.describe(error)
        }
        isSigningIn = false
    }
}
