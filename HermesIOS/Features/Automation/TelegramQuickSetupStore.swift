import Foundation

/// The Telegram quick setup, as the state the screen drives.
///
/// The desktop keeps this in the component itself
/// (apps/desktop/src/app/messaging/telegram-qr-setup.tsx); the phone keeps
/// it here so the screen stays a view.
@MainActor
@Observable
final class TelegramQuickSetupStore {
    private let client = HermesClient()

    private(set) var pairing: TelegramOnboardingStart?
    private(set) var phase: Phase = .idle
    private(set) var botUsername: String?
    private(set) var ownerUserID: String?
    var allowedUserIDs: [String] = []
    var errorMessage: String?
    var notice: String?

    enum Phase: Equatable {
        case idle
        case starting
        case waiting
        case ready
        case applying
        /// The gateway wrote the token and the allowlist.
        case done
    }

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// Ask the pairing service for a bot.
    func start() async {
        phase = .starting
        errorMessage = nil
        do {
            let start = try await client.startTelegramOnboarding()
            pairing = start
            phase = .waiting
        } catch {
            errorMessage = HermesStore.describe(error)
            phase = .idle
        }
    }

    /// Watch the pairing until Telegram confirms it.
    func checkStatus() async {
        guard let pairing else { return }
        do {
            let status = try await client.telegramOnboardingStatus(pairingID: pairing.pairing_id)
            switch status {
            case .ready(let username, let owner, _):
                botUsername = username
                ownerUserID = owner
                if let owner, !owner.isEmpty, allowedUserIDs.isEmpty {
                    allowedUserIDs = [owner]
                }
                phase = .ready
            case .waiting:
                break
            }
        } catch TelegramOnboardingError.expired {
            errorMessage = "這組配對已經失效，請重新開始設定。"
            phase = .idle
            self.pairing = nil
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Write the token and the allowlist.
    func apply() async -> TelegramOnboardingApply? {
        guard let pairing else { return nil }
        phase = .applying
        errorMessage = nil
        do {
            let result = try await client.applyTelegramOnboarding(
                pairingID: pairing.pairing_id,
                allowedUserIDs: allowedUserIDs
            )
            notice = result.needs_restart == true
                ? "已套用。閘道器會重新啟動以載入這個機器人。"
                : "已套用這個機器人。"
            phase = .done
            return result
        } catch {
            errorMessage = HermesStore.describe(error)
            phase = .ready
            return nil
        }
    }

    /// Give up on the pairing.
    func cancel() async {
        guard let pairing else { return }
        try? await client.cancelTelegramOnboarding(pairingID: pairing.pairing_id)
    }

    /// Telegram user ids are numbers.
    static func isValidUserID(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3, trimmed.count <= 20 else { return false }
        return trimmed.allSatisfy { $0.isNumber }
    }
}
