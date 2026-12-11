import Foundation
import Observation

/// User-facing preferences that are safe to keep in plain user defaults.
@Observable
final class AppSettings {
    enum ColorSchemePreference: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "跟隨系統"
            case .light: return "淺色"
            case .dark: return "深色"
            }
        }
    }

    // Connection
    var serverURL: String {
        didSet { UserDefaults.standard.set(serverURL, forKey: Keys.serverURL) }
    }
    var apiKey: String {
        didSet { KeychainStore.shared.set(apiKey, for: Keys.apiKey) }
    }
    var lastConnectedServer: String {
        didSet { UserDefaults.standard.set(lastConnectedServer, forKey: Keys.lastConnectedServer) }
    }

    // Appearance
    var colorScheme: ColorSchemePreference {
        didSet { UserDefaults.standard.set(colorScheme.rawValue, forKey: Keys.colorScheme) }
    }
    var accentID: String {
        didSet { UserDefaults.standard.set(accentID, forKey: Keys.accent) }
    }
    var ambientCanvasEnabled: Bool {
        didSet { UserDefaults.standard.set(ambientCanvasEnabled, forKey: Keys.ambient) }
    }
    var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: Keys.haptics) }
    }

    // Behaviour
    var voiceModeEnabled: Bool {
        didSet { UserDefaults.standard.set(voiceModeEnabled, forKey: Keys.voiceMode) }
    }
    var autoSpeakReplies: Bool {
        didSet { UserDefaults.standard.set(autoSpeakReplies, forKey: Keys.autoSpeak) }
    }
    var streamToolOutput: Bool {
        didSet { UserDefaults.standard.set(streamToolOutput, forKey: Keys.streamToolOutput) }
    }
    /// Desktop's opt-in reaction picker (apps/desktop/src/store/reactions-enabled.ts):
    /// off by default, the appearance screen owns it. Persisted reactions
    /// still render when it is off.
    var reactionsEnabled: Bool {
        didSet { UserDefaults.standard.set(reactionsEnabled, forKey: Keys.reactions) }
    }
    /// The desktop's `display.show_reasoning` (Settings → Chat → Reasoning
    /// Blocks; store/reasoning-disclosure.ts). On by default like the
    /// desktop's DEFAULT_CONFIG — turning it off is the exception, not the
    /// rule (a quoted "false" in config.yaml still means off there).
    var showReasoning: Bool {
        didSet { UserDefaults.standard.set(showReasoning, forKey: Keys.showReasoning) }
    }
    /// The desktop's hideThreadTimeline (Settings → Appearance; store/
    /// thread-timeline.ts, default false — the rail shows unless hidden):
    /// the right-edge conversation timeline rail. The desktop stores the
    /// hide form; the appearance screen keeps the show form, on by default.
    var showTimelineRail: Bool {
        didSet { UserDefaults.standard.set(showTimelineRail, forKey: Keys.showTimelineRail) }
    }
    var keepAwakeWhileStreaming: Bool {
        didSet { UserDefaults.standard.set(keepAwakeWhileStreaming, forKey: Keys.keepAwake) }
    }
    var textSize: TextSize {
        didSet { UserDefaults.standard.set(textSize.rawValue, forKey: Keys.textSize) }
    }

    // Notifications
    /// The desktop's native-notification master switch (the `enabled` field of
    /// `hermes:native-notifications`). Turning it off silences every kind.
    var nativeNotificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(nativeNotificationsEnabled, forKey: Keys.nativeNotificationsEnabled) }
    }
    /// The desktop's per-kind switches (the `kinds` field of the same blob),
    /// keyed by the desktop's kind ids. A kind that is absent is on, the way
    /// the desktop's defaults are.
    var nativeNotificationKinds: [String: Bool] {
        didSet { persistNativeNotificationKinds() }
    }
    /// The desktop's app-sounds mute (`hermes.desktop.hapticsMuted`): it
    /// silences the turn-end cue, the haptics and the notification sound.
    var hapticsMuted: Bool {
        didSet { UserDefaults.standard.set(hapticsMuted, forKey: Keys.hapticsMuted) }
    }
    /// The desktop's completion-sound variant
    /// (`hermes.desktop.completionSoundVariantId`); 0 is "no sound". The ids
    /// are this app's own list, not the desktop's fourteen WebAudio presets.
    var completionSoundVariantID: Int {
        didSet { UserDefaults.standard.set(completionSoundVariantID, forKey: Keys.completionSoundVariantID) }
    }

    enum TextSize: String, CaseIterable, Identifiable {
        case small, medium, large, xLarge
        var id: String { rawValue }
        var label: String {
            switch self {
            case .small: return "小"
            case .medium: return "標準"
            case .large: return "大"
            case .xLarge: return "特大"
            }
        }
        /// Multiplier applied to the body/UI steps.
        var scale: CGFloat {
            switch self {
            case .small: return 0.92
            case .medium: return 1.0
            case .large: return 1.10
            case .xLarge: return 1.22
            }
        }
    }

    private enum Keys {
        static let serverURL = "hermes.serverURL"
        static let apiKey = "hermes.apiKey"
        static let lastConnectedServer = "hermes.lastConnectedServer"
        static let colorScheme = "hermes.colorScheme"
        static let accent = "hermes.accent"
        static let ambient = "hermes.ambient"
        static let haptics = "hermes.haptics"
        static let voiceMode = "hermes.voiceMode"
        static let autoSpeak = "hermes.autoSpeak"
        static let streamToolOutput = "hermes.streamToolOutput"
        static let reactions = "hermes.reactions"
        static let showReasoning = "hermes.showReasoning"
        static let showTimelineRail = "hermes.showTimelineRail"
        static let keepAwake = "hermes.keepAwake"
        static let textSize = "hermes.textSize"
        static let nativeNotificationsEnabled = "hermes.nativeNotificationsEnabled"
        static let nativeNotificationKinds = "hermes.nativeNotificationKinds"
        static let hapticsMuted = "hermes.hapticsMuted"
        static let completionSoundVariantID = "hermes.completionSoundVariantID"
    }

    init() {
        let d = UserDefaults.standard
        serverURL = d.string(forKey: Keys.serverURL) ?? ""
        #if DEBUG
        // The key lives in the Keychain, but a UI test drives the simulator
        // where no keychain entry exists yet. Debug builds only.
        if let injected = ProcessInfo.processInfo.environment["HERMES_API_KEY"],
           !injected.isEmpty {
            apiKey = injected
        } else {
            apiKey = KeychainStore.shared.get(Keys.apiKey) ?? ""
        }
        #else
        apiKey = KeychainStore.shared.get(Keys.apiKey) ?? ""
        #endif
        lastConnectedServer = d.string(forKey: Keys.lastConnectedServer) ?? ""
        colorScheme = ColorSchemePreference(rawValue: d.string(forKey: Keys.colorScheme) ?? "system") ?? .system
        accentID = d.string(forKey: Keys.accent) ?? AccentOption.default.id
        ambientCanvasEnabled = d.object(forKey: Keys.ambient) as? Bool ?? true
        hapticsEnabled = d.object(forKey: Keys.haptics) as? Bool ?? true
        voiceModeEnabled = d.object(forKey: Keys.voiceMode) as? Bool ?? true
        autoSpeakReplies = d.object(forKey: Keys.autoSpeak) as? Bool ?? false
        streamToolOutput = d.object(forKey: Keys.streamToolOutput) as? Bool ?? true
        reactionsEnabled = d.object(forKey: Keys.reactions) as? Bool ?? false
        showReasoning = d.object(forKey: Keys.showReasoning) as? Bool ?? true
        showTimelineRail = d.object(forKey: Keys.showTimelineRail) as? Bool ?? true
        keepAwakeWhileStreaming = d.object(forKey: Keys.keepAwake) as? Bool ?? true
        textSize = TextSize(rawValue: d.string(forKey: Keys.textSize) ?? "medium") ?? .medium
        nativeNotificationsEnabled = d.object(forKey: Keys.nativeNotificationsEnabled) as? Bool ?? true
        if let data = d.data(forKey: Keys.nativeNotificationKinds),
           let stored = try? HermesCoding.decoder.decode([String: Bool].self, from: data) {
            nativeNotificationKinds = stored
        } else {
            nativeNotificationKinds = [:]
        }
        hapticsMuted = d.object(forKey: Keys.hapticsMuted) as? Bool ?? false
        completionSoundVariantID = d.object(forKey: Keys.completionSoundVariantID) as? Int ?? 1
    }

    /// The kinds live in one JSON blob, so a new kind does not need a user
    /// defaults key of its own.
    private func persistNativeNotificationKinds() {
        guard let data = try? HermesCoding.encoder.encode(nativeNotificationKinds) else { return }
        UserDefaults.standard.set(data, forKey: Keys.nativeNotificationKinds)
    }

    // MARK: - Derived

    var accent: AccentOption {
        AccentOption.all.first { $0.id == accentID } ?? AccentOption.default
    }

    /// A gateway on the same machine needs no key; one exposed on the network
    /// answers 401, and the connect screen says so. So the address alone is
    /// enough to try.
    var hasCredentials: Bool {
        !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var normalizedServerURL: URL? {
        var raw = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.lowercased().hasPrefix("http://") && !raw.lowercased().hasPrefix("https://") {
            // A public host is almost always TLS; a bare `hermes.example.com`
            // used to become `http://`, which iOS then refuses to load. Only a
            // machine on the local network is assumed to speak plain HTTP.
            raw = (Self.isLocalHost(in: raw) ? "http://" : "https://") + raw
        }
        return URL(string: raw)
    }

    /// Whether the typed address points at this device or a private network.
    static func isLocalHost(in raw: String) -> Bool {
        let host = raw
            .split(separator: "/").first.map(String.init)?
            .split(separator: ":").first.map(String.init) ?? raw
        let lowered = host.lowercased()
        if lowered == "localhost" || lowered == "127.0.0.1" || lowered == "[::1]" { return true }
        let parts = lowered.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        return false
    }
}
