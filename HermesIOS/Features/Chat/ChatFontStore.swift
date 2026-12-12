import Foundation
import Observation
import SwiftUI

// MARK: - The chat font

/// The typeface the chat transcript draws with, as a phone-local preference.
///
/// The desktop's settings has a chat/UI face picker that writes
/// `desktop.font_family` into config.yaml and paints it through the theme
/// (apps/desktop/src/themes/chat-font.ts,
/// apps/desktop/src/app/settings/chat-font-setting.tsx:24). The phone draws
/// with the faces it bundles (HermesFont: Oswald, Mona Sans, JetBrains Mono)
/// or the system face, so this store remembers which of those the transcript
/// uses. It is a phone-local preference: it does not travel to the desktop's
/// `desktop.font_family`, and the desktop's suggestion list (OpenDyslexic,
/// Inter, …) is not offered here because those faces are not on the phone.
@Observable
final class ChatFontStore {
    /// Every surface reads and writes the same one.
    static let shared = ChatFontStore()

    /// The choice's home.
    private static let key = "hermes.ios.chat.fontFamily"

    /// The faces the phone can actually draw.
    ///
    /// The default is the type scale's own face (Mona Sans); "system" is the
    /// platform face, which also tracks the reader's dynamic type; the other
    /// two are the app's remaining bundled faces.
    static let options: [(id: String, label: String)] = [
        ("", "預設"),
        ("system", "系統字體"),
        ("Oswald", "Oswald"),
        ("JetBrains Mono", "JetBrains Mono"),
    ]

    /// The selected family; empty means the default.
    var family: String {
        didSet { defaults.set(family, forKey: Self.key) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        family = defaults.string(forKey: Self.key) ?? ""
    }

    /// The font the transcript's message text draws with.
    ///
    /// The default and the bundled faces keep the type scale's size and weight
    /// (Typo.body is Mona Sans 15 regular, so a swap never reflows the row);
    /// the system face uses the platform body style instead.
    var bodyFont: Font {
        switch family {
        case "", "Mona Sans": return Typo.body
        case "system": return Font.system(.body)
        default: return Font.custom(family, size: 15).weight(.regular)
        }
    }
}
