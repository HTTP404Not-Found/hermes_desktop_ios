import AudioToolbox
import Foundation
import Observation
import UserNotifications

// MARK: - Kinds

/// The kinds the desktop's native notifications carry
/// (apps/desktop/src/store/native-notifications.ts, NATIVE_NOTIFICATION_KINDS).
/// The raw values are the desktop's own ids, so a preference stored here means
/// the same thing on both.
enum NotificationKind: String, CaseIterable, Identifiable, Sendable {
    case approval
    case input
    case turnDone
    case turnError
    case backgroundDone
    case inbox
    case credits
    case plugin

    var id: String { rawValue }

    /// The desktop's label, in the official Traditional Chinese wording.
    var label: String {
        switch self {
        case .approval: return "需要核准"
        case .input: return "需要輸入"
        case .turnDone: return "回覆就緒"
        case .turnError: return "本輪失敗"
        case .backgroundDone: return "背景工作完成"
        case .inbox: return "排程工作結果"
        case .credits: return "額度提醒"
        case .plugin: return "外掛通知"
        }
    }

    /// What this kind is for.
    var detail: String {
        switch self {
        case .approval: return "有指令正在等待你核准或拒絕。"
        case .input: return "Hermes 提出了問題，或需要密碼或密鑰。"
        case .turnDone: return "Hermes 完成了一輪對話。"
        case .turnError: return "回合錯誤。"
        case .backgroundDone: return "背景終端機指令已完成。"
        case .inbox: return "排程工作已完成，結果已送達收件匣。"
        case .credits: return "額度存取被暫停或恢復。"
        case .plugin: return "桌面外掛傳送了通知。"
        }
    }
}

// MARK: - Sounds

/// The turn-end cue this app can play.
///
/// The desktop ships fourteen WebAudio presets
/// (apps/desktop/src/lib/completion-sound.ts). iOS cannot synthesise those
/// without bundling audio files, so the phone offers the system's own short
/// sounds instead.
enum CompletionSound: Int, CaseIterable, Identifiable, Sendable {
    case none = 0
    case fanfare = 1
    case newMail = 2
    case tink = 3

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .none: return "無聲"
        case .fanfare: return "提示音"
        case .newMail: return "新郵件"
        case .tink: return "輕觸"
        }
    }

    /// The system sound this cue plays; nil means silence.
    var systemSoundID: UInt32? {
        switch self {
        case .none: return nil
        case .fanfare: return 1025
        case .newMail: return 1000
        case .tink: return 1057
        }
    }
}

// MARK: - Coordinator

/// The phone's half of the desktop's native notifications
/// (apps/desktop/src/store/native-notifications.ts).
///
/// Every guard the desktop applies before it hands a notification to the OS is
/// kept: the master switch, the per-kind switch, the one-second throttle and
/// the four-second quiet window after a reconnect.
///
/// One thing cannot be kept: the desktop raises a notification only while its
/// window is in the background, because a backgrounded Electron app still runs
/// its socket. iOS suspends a backgrounded app, so the websocket stops
/// delivering and there is no event to raise a notification from. The phone
/// therefore raises a local notification when the event reaches it — while the
/// app is running. Real background delivery would need the gateway to push
/// through APNs, and the reference gateway has no APNs path at all.
@MainActor
@Observable
final class NotificationCoordinator {
    static let shared = NotificationCoordinator()

    /// What the system says about this app's notification permission.
    enum Permission: Equatable {
        case unknown
        case notDetermined
        case granted
        case denied
        case provisional

        var isGranted: Bool { self == .granted || self == .provisional }
    }

    /// The category the approval notifications carry, with the 核准／拒絕
    /// buttons the desktop's approval notification has.
    static let approvalCategory = "hermes.approval"

    /// The last thing that happened, for the screen's banner.
    struct Notice: Equatable {
        enum Kind: Equatable {
            case info, success, error
        }

        let kind: Kind
        let message: String
    }

    private(set) var permission: Permission = .unknown
    private(set) var isReadingPermission = false
    private(set) var isRequestingPermission = false
    private(set) var notice: Notice?

    /// The preferences every dispatch reads.
    @ObservationIgnored private var settings: AppSettings?
    /// Answers an approval raised from a notification button. The store owns
    /// the gateway call, so it installs this.
    @ObservationIgnored var approvalHandler: ((String, String?, Bool) -> Void)?
    @ObservationIgnored private var lastFiredAt: [String: Date] = [:]
    @ObservationIgnored private var quietUntil: Date = .distantPast
    @ObservationIgnored private var didRegisterCategories = false
    @ObservationIgnored private let delegate = NotificationDelegate()

    private let center = UNUserNotificationCenter.current()

    private init() {}

    // MARK: Setup

    /// Hand the coordinator the preferences it reads when it raises a
    /// notification.
    func attach(settings: AppSettings) {
        self.settings = settings
    }

    /// Register the categories and take over the foreground presentation.
    /// Safe to call more than once.
    func registerCategories() {
        guard !didRegisterCategories else { return }
        didRegisterCategories = true
        let approve = UNNotificationAction(identifier: "approve", title: "核准", options: [])
        let reject = UNNotificationAction(identifier: "reject", title: "拒絕", options: [.destructive])
        let category = UNNotificationCategory(
            identifier: Self.approvalCategory,
            actions: [approve, reject],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
        delegate.onApproval = { [weak self] promptID, sessionID, approve in
            self?.handleApproval(promptID: promptID, sessionID: sessionID, approve: approve)
        }
        center.delegate = delegate
    }

    /// The first visit to the settings screen asks for permission: iOS only
    /// shows its prompt while the app is in the foreground, and this is the
    /// foreground moment the user asked for notifications.
    func prepare() async {
        registerCategories()
        await readPermission()
        if permission == .notDetermined {
            await requestPermission()
        }
    }

    /// Read what the system currently allows.
    func readPermission() async {
        isReadingPermission = true
        defer { isReadingPermission = false }
        let status = await center.notificationSettings()
        switch status.authorizationStatus {
        case .authorized: permission = .granted
        case .provisional: permission = .provisional
        case .denied: permission = .denied
        case .notDetermined: permission = .notDetermined
        case .ephemeral: permission = .provisional
        @unknown default: permission = .unknown
        }
    }

    /// Ask for permission. Only meaningful from a foreground action.
    func requestPermission() async {
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        registerCategories()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await readPermission()
            notice = Notice(
                kind: granted ? .success : .error,
                message: granted
                    ? "已允許傳送通知。"
                    : "沒有通知權限，桌面通知不會出現。"
            )
        } catch {
            await readPermission()
            notice = Notice(kind: .error, message: "無法取得通知權限：" + error.localizedDescription)
        }
    }

    // MARK: Dispatch

    /// The settings screen's test button. It bypasses the kind switches — the
    /// desktop's sendTestNativeNotification does the same — but not the
    /// system's permission.
    func sendTestNotification() async {
        registerCategories()
        await readPermission()
        guard permission.isGranted else {
            if permission == .notDetermined {
                await requestPermission()
            } else {
                notice = Notice(
                    kind: .error,
                    message: "系統沒有允許通知，測試通知不會出現。"
                )
            }
            return
        }
        let delivered = await dispatch(
            kind: .turnDone,
            title: "Hermes",
            body: "通知運作正常。",
            sessionID: nil,
            bypassingGates: true
        )
        notice = delivered
            ? Notice(
                kind: .success,
                message: "測試已傳送。若沒有出現，請檢查系統通知權限與專注模式／勿擾模式。"
            )
            : Notice(kind: .error, message: "這次測試通知沒有送出。")
    }

    /// Raise a local notification, applying the same guards the desktop
    /// applies before it hands one to the OS.
    ///
    /// The settings screen's test button passes bypassingGates: the desktop's
    /// sendTestNativeNotification reaches the OS without the preference,
    /// quiet-window or throttle checks, so a test is never swallowed by a
    /// switch the user is trying to test.
    @discardableResult
    func dispatch(
        kind: NotificationKind,
        title: String,
        body: String?,
        sessionID: String?,
        promptID: String? = nil,
        approvalRequest: Bool = false,
        bypassingGates: Bool = false
    ) async -> Bool {
        registerCategories()
        guard let settings else { return false }
        if !bypassingGates {
            guard settings.nativeNotificationsEnabled && isEnabled(kind, settings: settings) else {
                return false
            }
            // A reconnect replays state that already existed; that replay must
            // not raise a notification (store/notify-baseline.ts).
            guard Date() >= quietUntil else { return false }
            guard !throttled(kind: kind, sessionID: sessionID) else { return false }
        }

        let content = UNMutableNotificationContent()
        content.title = title
        if let body, !body.isEmpty {
            content.body = body
        }
        // The desktop's app-sounds mute also silences the OS notification
        // sound (store/native-notifications.ts dispatchNativeNotification).
        content.sound = settings.hapticsMuted ? nil : .default
        var userInfo: [String: String] = ["kind": kind.rawValue]
        if let promptID { userInfo["prompt_id"] = promptID }
        if let sessionID { userInfo["session_id"] = sessionID }
        content.userInfo = userInfo
        if approvalRequest {
            content.categoryIdentifier = Self.approvalCategory
        }
        return await add(content)
    }

    /// Open the quiet window the desktop opens after every socket connect.
    func markBaseline() {
        quietUntil = Date().addingTimeInterval(4)
    }

    // MARK: Sound

    /// The turn-end cue. The mute switch silences it, and the "無聲" variant
    /// never plays anything. The preview path passes `bypassingMute` so the
    /// sound can still be compared with the cue muted.
    func playCompletionSound(bypassingMute: Bool = false) {
        guard let settings else { return }
        if settings.hapticsMuted && !bypassingMute { return }
        let variant = CompletionSound(rawValue: settings.completionSoundVariantID) ?? .fanfare
        guard let soundID = variant.systemSoundID else { return }
        AudioServicesPlaySystemSound(soundID)
    }

    /// The turn-end haptic. The phone's own 觸覺回饋 preference decides
    /// whether it fires, and the app-sounds mute silences it too.
    func playHaptic() {
        guard let settings, settings.hapticsEnabled, !settings.hapticsMuted else { return }
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }

    // MARK: Helpers

    /// A kind that is not in the stored map is on: the desktop's defaults
    /// have every kind enabled.
    private func isEnabled(_ kind: NotificationKind, settings: AppSettings) -> Bool {
        settings.nativeNotificationKinds[kind.rawValue] ?? true
    }

    /// The desktop collapses a repeated kind+session inside one second
    /// (store/native-notifications.ts throttled).
    private func throttled(kind: NotificationKind, sessionID: String?) -> Bool {
        let now = Date()
        for (key, at) in lastFiredAt where now.timeIntervalSince(at) >= 1 {
            lastFiredAt.removeValue(forKey: key)
        }
        let key = kind.rawValue + ":" + (sessionID ?? "")
        if lastFiredAt[key] != nil { return true }
        lastFiredAt[key] = now
        return false
    }

    private func add(_ content: UNMutableNotificationContent) async -> Bool {
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        return await withCheckedContinuation { continuation in
            center.add(request) { error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    private func handleApproval(promptID: String, sessionID: String?, approve: Bool) {
        approvalHandler?(promptID, sessionID, approve)
    }
}

// MARK: - Delegate

/// The notification centre's delegate.
///
/// It is a separate object because the centre's protocol inherits from
/// NSObject, and the coordinator is an observable Swift class that has no
/// business inheriting from it.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// Answers the 核准／拒絕 buttons the approval notification carries.
    var onApproval: (@MainActor (String, String?, Bool) -> Void)?

    /// The notification is raised while the app is running, so the banner has
    /// to be presented here — iOS drops a foreground notification otherwise.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let approve: Bool
        switch response.actionIdentifier {
        case "approve": approve = true
        case "reject": approve = false
        default: return
        }
        let promptID = userInfo["prompt_id"] as? String ?? ""
        guard !promptID.isEmpty else { return }
        let sessionID = userInfo["session_id"] as? String
        await onApproval?(promptID, sessionID, approve)
    }
}
