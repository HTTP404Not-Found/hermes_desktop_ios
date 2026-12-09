import AuthenticationServices
import SwiftUI
import UIKit

/// The browser a PKCE sign-in needs.
///
/// A provider whose callback is a custom scheme hands the code back to the
/// app; one whose callback is a loopback address on the gateway's own host is
/// caught by the gateway, and the browser is only the way over.
@MainActor
final class OAuthBrowserSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// Open the URL and answer the callback URL, or nil when the flow did not
    /// come back through the app.
    func open(url: URL, callbackScheme: String) async -> URL? {
        await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { url, _ in
                continuation.resume(returning: url)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.session = session
            session.start()
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

/// One provider's sign-in.
///
/// The gateway owns the OAuth session; the phone carries the browser, shows
/// the device code when the flow asks for one, and waits for the gateway's
/// verdict.
struct OAuthSignInSheet: View {
    let provider: OAuthProviderInfo

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var client = HermesClient()
    @State private var browser = OAuthBrowserSession()
    @State private var start: OAuthStartResponse?
    @State private var status: OAuthPollResponse?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var pollTask: Task<Void, Never>?
    /// The free tier's handoff, when the sign-in started one.
    @State private var handoff: NousHandoffStatus?
    @State private var handoffTask: Task<Void, Never>?

    private var isApproved: Bool { status?.isApproved == true }

    var body: some View {
        NavigationStack {
            List {
                stateSection
                if let start, start.isDeviceCode {
                    codeSection(start)
                }
                handoffSection
                actionSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle(provider.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") {
                        cancel()
                        dismiss()
                    }
                }
            }
            .task {
                await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
                await NousHandoffREST.shared.configure(
                    baseURL: settings.normalizedServerURL,
                    apiKey: settings.apiKey
                )
            }
            .onDisappear {
                pollTask?.cancel()
                handoffTask?.cancel()
            }
        }
    }

    // MARK: - Sections

    private var stateSection: some View {
        Section {
            if isApproved {
                Label("已完成登入", systemImage: "checkmark.circle.fill")
                    .font(Typo.body)
                    .foregroundStyle(Palette.badgeGreen)
                if let email = status?.accountEmail, !email.isEmpty {
                    SettingsDetailRow(key: "帳號", value: email)
                }
                if let model = status?.model, !model.isEmpty {
                    SettingsDetailRow(key: "預設模型", value: model)
                }
            } else if let reason = status?.reason, !reason.isEmpty {
                SettingsDetailRow(key: "狀態", value: reason)
            } else if isWorking {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("等待瀏覽器完成授權…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
            } else {
                Text(provider.subtitle ?? "連接這個供應商，代理才能使用它的模型。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            if let planNotice = provider.planNotice, !planNotice.isEmpty {
                Text(planNotice)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }

            if let errorMessage {
                InlineBanner(kind: .error, title: "登入失敗", message: errorMessage)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        } header: {
            SettingsSectionLabel(title: "狀態")
        }
    }

    private func codeSection(_ start: OAuthStartResponse) -> some View {
        Section {
            if let code = start.userCode, !code.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("在瀏覽器輸入這個代碼")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                    Text(code)
                        .font(.custom(HermesFont.mono, size: 28).weight(.bold))
                        .foregroundStyle(Palette.textPrimary)
                    Button {
                        UIPasteboard.general.string = code
                    } label: {
                        Label("複製代碼", systemImage: "doc.on.doc")
                            .font(Typo.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
                }
            }
            if let url = start.verificationUrl, !url.isEmpty {
                Button {
                    openVerification(url)
                } label: {
                    Label("開啟驗證頁面", systemImage: "safari.fill")
                        .font(Typo.body)
                }
            }
        } header: {
            SettingsSectionLabel(title: "裝置代碼")
        }
    }

    /// The free tier's handoff, when the sign-in started one.
    @ViewBuilder
    private var handoffSection: some View {
        if let handoff {
            Section {
                ForEach(handoff.lines ?? [], id: \.self) { line in
                    Text(line)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
                if handoff.isMoving {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在把免費層的應用搬到這個帳號…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            } header: {
                SettingsSectionLabel(title: "免費層搬移")
            }
        }
    }

    private var actionSection: some View {
        Section {
            if isApproved {
                Button("完成") { dismiss() }
                    .font(Typo.body.weight(.semibold))
            } else {
                Button {
                    Task { await begin() }
                } label: {
                    HStack {
                        Text(provider.signInLabel ?? "登入")
                        Spacer()
                        if isWorking {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isWorking)
            }

            if let url = provider.docsUrl, !url.isEmpty, let parsed = URL(string: url) {
                Link(destination: parsed) {
                    Label("開啟說明文件", systemImage: "book.closed")
                        .font(Typo.body)
                }
            }
        }
    }

    // MARK: - Flow

    private func begin() async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response = try await client.startOAuth(providerID: provider.id)
            start = response
            if let authUrl = response.authUrl, let parsed = URL(string: authUrl) {
                await openAuthorization(parsed)
            }
            await follow(sessionID: response.sessionId, interval: response.pollInterval ?? 3)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Carry the browser over to the provider. A custom-scheme callback comes
    /// back to the app; a loopback callback is caught by the gateway itself,
    /// so the browser is only the way over.
    private func openAuthorization(_ url: URL) async {
        let scheme = url.scheme ?? ""
        if !scheme.isEmpty, scheme != "http", scheme != "https" {
            _ = await browser.open(url: url, callbackScheme: scheme)
            return
        }
        await UIApplication.shared.open(url)
    }

    /// Wait for the gateway's verdict.
    private func follow(sessionID: String?, interval: Int) async {
        guard let sessionID else { return }
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                do {
                    let response = try await client.pollOAuth(
                        providerID: provider.id,
                        sessionID: sessionID,
                        wait: 0
                    )
                    status = response
                    if response.isApproved {
                        isWorking = false
                        // A Nous sign-in can leave a handoff behind: the free
                        // tier's apps moving to the account that replaced it.
                        if let handoff = response.handoffStatus, handoff.isMoving {
                            self.handoff = handoff
                            followHandoff(handoff)
                        } else if let handoff = response.handoffStatus {
                            self.handoff = handoff
                        }
                        return
                    }
                    if let error = response.errorMessage, !error.isEmpty {
                        errorMessage = error
                        isWorking = false
                        return
                    }
                    if (response.status ?? "").lowercased() == "cancelled" {
                        errorMessage = "登入已取消。"
                        isWorking = false
                        return
                    }
                } catch {
                    errorMessage = HermesStore.describe(error)
                    isWorking = false
                    return
                }
                try? await Task.sleep(for: .seconds(max(1, interval)))
            }
        }
    }

    /// Follow the free tier's handoff while it moves.
    ///
    /// The desktop asks the gateway with the token it already shows, and the
    /// answer comes back as soon as that token changes
    /// (apps/desktop/src/store/free-tier-sign-in.ts). A failed read keeps the
    /// last answer up and backs off; after four failures it stops asking.
    private func followHandoff(_ current: NousHandoffStatus) {
        handoffTask?.cancel()
        handoffTask = Task {
            var status = current
            var failures = 0
            while !Task.isCancelled, status.isMoving {
                let asked = Date()
                do {
                    status = try await NousHandoffREST.shared.handoffStatus(since: status.updatedAt)
                    failures = 0
                } catch {
                    failures += 1
                    if failures > 4 { return }
                    try? await Task.sleep(for: .seconds(2 << failures))
                    continue
                }
                handoff = status
                if !status.isMoving { return }
                // The gateway may answer at once, so the loop never asks
                // again sooner than two seconds.
                let elapsed = Date().timeIntervalSince(asked)
                if elapsed < 2 {
                    try? await Task.sleep(for: .seconds(2 - elapsed))
                }
            }
        }
    }

    private func openVerification(_ url: String) {
        guard let parsed = URL(string: url) else { return }
        UIApplication.shared.open(parsed)
    }

    private func cancel() {
        pollTask?.cancel()
        pollTask = nil
        if let sessionID = start?.sessionId {
            Task { try? await client.cancelOAuthSession(sessionID: sessionID) }
        }
    }
}
