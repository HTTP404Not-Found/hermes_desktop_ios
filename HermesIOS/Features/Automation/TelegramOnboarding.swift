import Foundation

// MARK: - Telegram quick setup

/// The pairing the Nous service mints for a Telegram bot.
///
/// The desktop's "Quick setup" (apps/desktop/src/app/messaging/telegram-qr-setup.tsx)
/// shows the pairing's QR, waits for Telegram to confirm it, lets the reader
/// review the allowlist and applies it.
struct TelegramOnboardingStart: Decodable, Sendable {
    var pairing_id: String
    var deep_link: String
    var qr_payload: String
    var expires_at: String
    var suggested_username: String
}

/// Where a pairing stands.
enum TelegramOnboardingStatus: Decodable, Sendable {
    /// The reader has not confirmed the QR yet.
    case waiting(expiresAt: String)
    /// Telegram confirmed it: the bot exists and has an owner.
    case ready(botUsername: String?, ownerUserID: String?, expiresAt: String)

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let status = try c.decode(String.self, forKey: .status)
        let expiresAt = (try? c.decode(String.self, forKey: .expires_at)) ?? ""
        switch status {
        case "ready":
            self = .ready(
                botUsername: try? c.decodeIfPresent(String.self, forKey: .bot_username),
                ownerUserID: try? c.decodeIfPresent(String.self, forKey: .owner_user_id),
                expiresAt: expiresAt
            )
        default:
            self = .waiting(expiresAt: expiresAt)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case status, expires_at, bot_username, owner_user_id
    }
}

/// What the gateway did when the pairing was applied.
struct TelegramOnboardingApply: Decodable, Sendable {
    var ok: Bool?
    var platform: String?
    var bot_username: String?
    var needs_restart: Bool?
    var restart_action: String?
    var restart_error: String?
    var restart_started: Bool?
    var restart_pid: Int?
}

/// A pairing that expired or was claimed by someone else.
///
/// The service answers 410 for those, and the desktop treats it as final
/// (apps/desktop/src/app/messaging/telegram-qr-setup.tsx,
/// `isTerminalTelegramOnboardingError`).
enum TelegramOnboardingError: Error {
    /// The pairing is gone for good — the reader has to start a new one.
    case expired
    case other(String)

    /// How long the pairing has left, as "分:秒".
    static func expiry(of expiresAt: String, now: Date = Date()) -> String? {
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: expiresAt) else { return nil }
        let seconds = Int(ceil(date.timeIntervalSince(now)))
        guard seconds > 0 else { return nil }
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
