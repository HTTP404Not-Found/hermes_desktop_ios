import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The Telegram "Quick setup" screen.
///
/// The desktop's sheet (apps/desktop/src/app/messaging/telegram-qr-setup.tsx)
/// asks the pairing service for a bot, shows the QR, waits for Telegram to
/// confirm it, lets the reader review the allowlist and applies it.
///
/// The QR itself is drawn with CoreImage: the project keeps its promise of no
/// third-party dependencies, so no QR library is added.
struct TelegramQuickSetupView: View {
    /// The platform row this setup belongs to.
    var platformName: String
    /// Called once the gateway has written the token and the allowlist.
    var onApplied: (TelegramOnboardingApply) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var store = TelegramQuickSetupStore()
    @State private var newUserID = ""
    @State private var pollTask: Task<Void, Never>?

    /// How long the pairing has left.
    private var expiry: String? {
        guard let pairing = store.pairing else { return nil }
        return TelegramOnboardingError.expiry(of: pairing.expires_at)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                switch store.phase {
                case .idle, .starting:
                    idleBody
                case .waiting:
                    waitingBody
                case .ready:
                    readyBody
                case .applying:
                    applyingBody
                case .done:
                    doneBody
                }

                if let errorMessage = store.errorMessage {
                    InlineBanner(kind: .error, title: errorMessage)
                }
                if let notice = store.notice {
                    InlineBanner(kind: .success, title: notice)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.space4)
            .navigationTitle("設定 \(platformName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("關閉") { close() }
                }
            }
            .task {
                await store.configure(with: settings)
                if store.phase == .idle {
                    await store.start()
                    startPolling()
                }
            }
        }
    }

    // MARK: - Pieces

    /// Nothing has been asked for yet.
    private var idleBody: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("這個閘道器可以幫你直接建立一個 \(platformName) 機器人，不必手動找 BotFather。")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
            if store.phase == .starting {
                ProgressView("正在請配對服務準備…")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                PrimaryButton(title: "開始設定", systemImage: "qrcode") {
                    Task {
                        await store.start()
                        // A retry has to watch the pairing too, or it would
                        // sit in the waiting state for ever.
                        if store.phase == .waiting { startPolling() }
                    }
                }
            }
        }
    }

    /// The QR is on screen; waiting for Telegram to confirm it.
    private var waitingBody: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            if let pairing = store.pairing {
                if let image = QRImageRenderer.image(for: pairing.qr_payload) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 224, height: 224)
                        .frame(maxWidth: .infinity)
                        .padding(Metrics.space3)
                        .background {
                            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                                .fill(Color.white)
                        }
                        .accessibilityLabel("掃描這個 QR 以連結 \(platformName)")
                }
                Text("用 \(platformName) 掃描這個 QR。確認之後這裡會自動往下走。")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                if !pairing.deep_link.isEmpty {
                    Text(pairing.deep_link)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textTertiary)
                        .textSelection(.enabled)
                }
                if let expiry {
                    Label("這組配對還有 \(expiry)", systemImage: "clock")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            ProgressView("等待 \(platformName) 確認…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
    }

    /// Telegram confirmed it: the reader picks who may talk to the bot.
    private var readyBody: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("機器人已經建好了。")
                .font(Typo.callout)
                .foregroundStyle(Palette.textPrimary)
            if let username = store.botUsername {
                Text("@\(username)")
                    .font(Typo.monoTitle)
                    .foregroundStyle(Palette.textPrimary)
            }

            Text("允許哪些使用者可以私訊這個機器人")
                .font(Typo.meta)
                .foregroundStyle(Palette.textSecondary)

            ForEach(store.allowedUserIDs, id: \.self) { id in
                HStack {
                    Text(id)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textPrimary)
                    Spacer(minLength: 0)
                    Button {
                        store.allowedUserIDs.removeAll { $0 == id }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除使用者 \(id)")
                }
            }

            HStack(spacing: Metrics.space2) {
                TextField("使用者數字 ID", text: $newUserID)
                    .textFieldStyle(.plain)
                    .font(Typo.monoSmall)
                    .keyboardType(.numberPad)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                    }
                Button("加入") { addUserID() }
                    .font(Typo.meta)
                    .disabled(!TelegramQuickSetupStore.isValidUserID(newUserID))
            }

            PrimaryButton(
                title: "套用",
                systemImage: "checkmark",
                isEnabled: !store.allowedUserIDs.isEmpty
            ) {
                Task {
                    if let result = await store.apply() { onApplied(result) }
                }
            }
        }
    }

    private var applyingBody: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            ProgressView("正在套用…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    /// The gateway took the token and the allowlist.
    private var doneBody: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Label("設定完成", systemImage: "checkmark.circle.fill")
                .font(Typo.callout)
                .foregroundStyle(Palette.badgeGreen)
            if let username = store.botUsername {
                Text("@\(username)")
                    .font(Typo.monoTitle)
                    .foregroundStyle(Palette.textPrimary)
            }
            PrimaryButton(title: "完成", systemImage: "checkmark") {
                dismiss()
            }
        }
    }

    // MARK: - Actions

    /// Watch the pairing until Telegram confirms it.
    ///
    /// The desktop polls the same way (apps/desktop/src/app/messaging/
    /// telegram-qr-setup.tsx): every couple of seconds, until the bot exists
    /// or the pairing is gone for good.
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await store.checkStatus()
                // The bot is there, or the pairing expired: either way the
                // waiting is over.
                if store.phase == .ready || store.phase == .idle { return }
            }
        }
    }

    private func addUserID() {
        let trimmed = newUserID.trimmingCharacters(in: .whitespaces)
        guard TelegramQuickSetupStore.isValidUserID(trimmed) else { return }
        if !store.allowedUserIDs.contains(trimmed) {
            store.allowedUserIDs.append(trimmed)
        }
        newUserID = ""
    }

    private func close() {
        pollTask?.cancel()
        // A pairing that was already applied is finished: cancelling it would
        // throw away a bot the gateway has already taken.
        if store.phase != .done {
            Task { await store.cancel() }
        }
        dismiss()
    }
}

/// Draws a QR code with CoreImage.
///
/// The project ships no third-party dependencies, so the QR encoder is the
/// system's own.
enum QRImageRenderer {
    static func image(for payload: String) -> UIImage? {
        guard !payload.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let image = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
