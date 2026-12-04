import SwiftUI

/// The desktop bundles three OFL fonts for the Portal shell: Oswald for
/// display, Mona Sans for every other line of UI, JetBrains Mono for paths,
/// ids, code and an agent's own words. The iOS port ships the same three
/// files, so a heading looks like the desktop's heading.
enum HermesFont {
    static let display = "Oswald"
    static let body = "Mona Sans"
    static let mono = "JetBrains Mono"
}

/// The type scale.
///
/// The desktop's steps are 40 / 30 / 20 for display and 14 / 12 for UI. A
/// phone reads a step larger than a desktop window — 14pt body is fine in a
/// dense table but small in a chat transcript — so the body and UI steps are
/// nudged up by one point while the display steps and the whole hierarchy
/// stay as designed. Text fields are never below 16pt: iOS zooms into any
/// focused field smaller than that.
///
/// All three faces are variable fonts, so `.weight(...)` drives the weight
/// axis rather than swapping to a separate file.
enum Typo {
    // Display — Oswald, Regular, tracking -1
    static let displayXL = Font.custom(HermesFont.display, size: 34).weight(.regular)
    static let displayLG = Font.custom(HermesFont.display, size: 26).weight(.regular)
    static let displaySM = Font.custom(HermesFont.display, size: 20).weight(.regular)

    // Section heading, stat value
    static let section = Font.custom(HermesFont.body, size: 15).weight(.semibold)

    // Row label, button, tab, input value
    static let body = Font.custom(HermesFont.body, size: 15).weight(.regular)
    static let callout = Font.custom(HermesFont.body, size: 14).weight(.regular)
    static let ui = Font.custom(HermesFont.body, size: 15).weight(.regular)

    // Timestamps, row meta, the composer's model row
    static let meta = Font.custom(HermesFont.body, size: 13).weight(.regular)
    static let subhead = Font.custom(HermesFont.body, size: 13).weight(.regular)

    // Nav counts, tags, keycaps
    static let micro = Font.custom(HermesFont.body, size: 12).weight(.medium)

    // UPPERCASE group labels, table headers
    static let caption = Font.custom(HermesFont.body, size: 12).weight(.semibold)

    // UPPERCASE DEFAULT / RUNNING / EMPTY chips
    static let chip = Font.custom(HermesFont.body, size: 12).weight(.semibold)

    // Text fields — never smaller than 16 (iOS zoom rule).
    static let field = Font.custom(HermesFont.body, size: 16).weight(.regular)

    // Monospace — paths, ids, code
    static let mono = Font.custom(HermesFont.mono, size: 13).weight(.regular)
    static let monoSmall = Font.custom(HermesFont.mono, size: 11).weight(.regular)
    static let monoTitle = Font.custom(HermesFont.mono, size: 13).weight(.semibold)
}

/// Semantic text treatments layered on top of the raw type scale.
extension View {
    func screenTitle(_ font: Font = Typo.displayLG) -> some View {
        self.font(font)
            .foregroundStyle(Palette.textPrimary)
            .tracking(-0.5)
    }

    func sectionLabel() -> some View {
        self.font(Typo.caption)
            .foregroundStyle(Palette.textTertiary)
            .textCase(.uppercase)
            .tracking(0.6)
    }

    func monoStyle(_ font: Font = Typo.mono) -> some View {
        self.font(font)
            .foregroundStyle(Palette.textSecondary)
    }
}
