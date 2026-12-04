import SwiftUI

// MARK: - Hex helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// Light/dark adaptive colour from two packed RGB values.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light)
        })
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Raw primitives
//
// Ported verbatim from the Hermes Portal token set
// (apps/desktop/src/app/redesign/tokens/raw.css). These are theme-independent:
// a *role* below chooses among them, exactly as colour.css does.

enum Primitive {
    // Brand fills
    static let blue = Color(hex: 0x0000F2)
    static let blueInkDark = Color(hex: 0x8585FF)

    static let violet = Color(hex: 0x6D28D9)
    static let violetInkDark = Color(hex: 0xB79CFF)

    static let pink = Color(hex: 0xB0124F)
    static let pinkInkDark = Color(hex: 0xFF80B0)

    static let red = Color(hex: 0xC40D0D)
    static let redInkLight = Color(hex: 0xB00C0C)
    static let redInkDark = Color(hex: 0xFF8080)

    static let orangeDeep = Color(hex: 0xA33F00)
    static let orangeInkDark = Color(hex: 0xFF9A52)

    static let yellow = Color(hex: 0xF2F200)
    static let yellowInkLight = Color(hex: 0x666000)

    static let greenDeep = Color(hex: 0x086B36)
    static let greenInkDark = Color(hex: 0x3FD68A)

    static let cyan = Color(hex: 0x00F2F2)
    static let cyanInkLight = Color(hex: 0x00696B)

    // Ink
    static let navy = Color(hex: 0x0B0B24)
    static let white = Color(hex: 0xF2F2F2)
    static let pureWhite = Color(hex: 0xFFFFFF)
    static let black = Color(hex: 0x000000)

    // Semantic
    static let green = Color(hex: 0x00F279)
    static let mintDeep = Color(hex: 0x0F6D4A)
    static let orange = Color(hex: 0xF27900)
    static let amber = Color(hex: 0xF2C230)

    static let danger = Color(hex: 0xA22A20)
    static let dangerSoft = Color(hex: 0xCC8A84)
    static let dangerBright = Color(hex: 0xFF7373)

    static let gray = Color(hex: 0x797979)
}

// MARK: - Accents
//
// The eight colours of the desktop's "Make it yours" gesture. Each carries the
// fill, the ink on it, and the brand ink on light and dark surfaces.

struct AccentOption: Identifiable, Hashable {
    let id: String
    let name: String
    let fill: Color
    let onFill: Color
    let inkLight: Color
    let inkDark: Color

    static let all: [AccentOption] = [
        AccentOption(
            id: "blue", name: "藍",
            fill: Primitive.blue, onFill: Primitive.white,
            inkLight: Primitive.blue, inkDark: Primitive.blueInkDark
        ),
        AccentOption(
            id: "violet", name: "紫",
            fill: Primitive.violet, onFill: Primitive.white,
            inkLight: Primitive.violet, inkDark: Primitive.violetInkDark
        ),
        AccentOption(
            id: "pink", name: "桃紅",
            fill: Primitive.pink, onFill: Primitive.white,
            inkLight: Primitive.pink, inkDark: Primitive.pinkInkDark
        ),
        AccentOption(
            id: "red", name: "紅",
            fill: Primitive.red, onFill: Primitive.white,
            inkLight: Primitive.redInkLight, inkDark: Primitive.redInkDark
        ),
        AccentOption(
            id: "orange", name: "橘",
            fill: Primitive.orangeDeep, onFill: Primitive.white,
            inkLight: Primitive.orangeDeep, inkDark: Primitive.orangeInkDark
        ),
        AccentOption(
            id: "yellow", name: "黃",
            fill: Primitive.yellow, onFill: Primitive.navy,
            inkLight: Primitive.yellowInkLight, inkDark: Primitive.yellow
        ),
        AccentOption(
            id: "green", name: "綠",
            fill: Primitive.green, onFill: Primitive.navy,
            inkLight: Primitive.greenDeep, inkDark: Primitive.green
        ),
        AccentOption(
            id: "cyan", name: "青",
            fill: Primitive.cyan, onFill: Primitive.navy,
            inkLight: Primitive.cyanInkLight, inkDark: Primitive.cyan
        ),
    ]

    static let `default` = all[0]
}

// MARK: - Roles
//
// The resolved colour roles. The desktop derives these from CSS custom
// properties; the iOS port resolves them the same way — one place, so a skin
// change is a one-line edit here rather than a sweep through the views.

enum Palette {
    // Surfaces
    static let canvas = Color.adaptive(light: 0xF2F2F2, dark: 0x0A0A14)
    static let stage = Color.adaptive(light: 0xFFFFFF, dark: 0x0E0E23)
    static let sidebar = Color.adaptive(light: 0xF6F6F6, dark: 0x0C0C1C)
    static let elevated = Color.adaptive(light: 0xFFFFFF, dark: 0x0D0D1E)
    static let sunken = Color.adaptive(light: 0xECECEC, dark: 0x08080F)

    // Hairlines
    static let hairline = Color.adaptive(light: 0x1A1A1A, dark: 0xFFFFFF)
    static let separator = Color.adaptive(light: 0x000000, dark: 0xFFFFFF).opacity(0.14)
    static let separatorStrong = Color.adaptive(light: 0x000000, dark: 0xFFFFFF).opacity(0.28)

    // The ink ladder: base ink at a fixed alpha, readable on every surface.
    static let textPrimary = Color.adaptive(light: 0x000000, dark: 0xF2F2F2)
    static let textSecondary = Color.adaptive(light: 0x000000, dark: 0xF2F2F2).opacity(0.70)
    static let textTertiary = Color.adaptive(light: 0x000000, dark: 0xF2F2F2).opacity(0.64)
    static let textQuaternary = Color.adaptive(light: 0x000000, dark: 0xF2F2F2).opacity(0.60)

    // Status labels — each pair clears 4.5:1 in both modes.
    static let badgeGreen = Color(hex: 0x007A3D)
    static let badgeGreenTint = Color(hex: 0xE6F4EC)
    static let badgeRed = Color(hex: 0xB42318)
    static let badgeRedTint = Color(hex: 0xFDECEC)
    static let badgeAmber = Color(hex: 0x8A4B00)
    static let badgeAmberTint = Color(hex: 0xFFF4E0)
    static let badgeNeutralStrong = Color(hex: 0x2B2B3D)
    static let badgeNeutralInk = Color(hex: 0xE8E8F0)
    static let badgeNeutralInkStrong = Color(hex: 0x3F3F46)
    static let badgeNeutralTint = Color(hex: 0xECECEF)

    static let live = Primitive.green
    static let warning = Primitive.orange
    static let danger = Primitive.danger
    static let dangerBright = Primitive.dangerBright

    // A neutral fill for a hovered/selected row, at the ink ladder's steps.
    static let fill4 = Color.adaptive(light: 0x000000, dark: 0xFFFFFF).opacity(0.04)
    static let fill8 = Color.adaptive(light: 0x000000, dark: 0xFFFFFF).opacity(0.08)
    static let fill14 = Color.adaptive(light: 0x000000, dark: 0xFFFFFF).opacity(0.14)
}

// MARK: - Metrics
//
// Spacing is Tailwind's 4px scale in the desktop; the named geometry below is
// the set every page shares. Radii are the Portal's shape scale.

enum Metrics {
    // Spacing scale
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32
    static let space10: CGFloat = 40

    /// A phone's tighter rhythm — the desktop's `--portal-space-compact`.
    static let compact: CGFloat = 12
    static let tight: CGFloat = 8

    /// WCAG 2.5.5 minimum hit area.
    static let touchTarget: CGFloat = 44

    /// The page frame's inset.
    static let frameInset: CGFloat = 20
    /// The content column every page centres in its stage.
    static let columnPage: CGFloat = 980
    /// The conversation column.
    static let columnConversation: CGFloat = 960

    /// The horizontal margin every screen keeps from its edges.
    static let gutter: CGFloat = 16

    // Shape scale (shape.css)
    static let radiusChip: CGFloat = 2
    static let radiusControl: CGFloat = 3
    static let radiusCard: CGFloat = 4
    static let radiusSurface: CGFloat = 6
    static let radiusFloating: CGFloat = 8
    static let radiusPanel: CGFloat = 9
    static let radiusTile: CGFloat = 12
    static let radiusFrame: CGFloat = 15
    static let radiusRound: CGFloat = 999

    static let hairline: CGFloat = 1
    static let disabledOpacity: Double = 0.4

    /// Shadows — only floating things cast one.
    static let shadowFloating = (radius: 24.0, y: 8.0, opacity: 0.5)
    static let shadowWorkspace = (radius: 30.0, y: -4.0, opacity: 0.2)
}

// MARK: - Gradients

extension ShapeStyle where Self == LinearGradient {
    /// The brand fill, softened toward its tint so large areas do not vibrate.
    static func accentFill(_ accent: Color) -> LinearGradient {
        LinearGradient(
            colors: [accent, accent.opacity(0.82)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// The portal's brand ramp for a selected row: the accent at 25% over the
    /// surface, the way the desktop tints a selection.
    static func brandSelection(_ accent: Color) -> LinearGradient {
        LinearGradient(
            colors: [accent.opacity(0.25), accent.opacity(0.16)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Ambient canvas
//
// The desktop paints a launch artwork behind translucent veils. A phone gets
// the same idea in miniature: one soft wash of the accent behind the content.

struct AmbientCanvas: View {
    var accent: Color = Primitive.blue
    var intensity: Double = 1

    @Environment(\.colorScheme) private var scheme
    @State private var drift = false

    var body: some View {
        ZStack {
            Palette.canvas

            Circle()
                .fill(accent.opacity((scheme == .dark ? 0.22 : 0.10) * intensity))
                .frame(width: 460, height: 460)
                .blur(radius: 110)
                .offset(x: drift ? -140 : -200, y: drift ? -280 : -330)
                .animation(.easeInOut(duration: 16).repeatForever(autoreverses: true), value: drift)

            Circle()
                .fill(Primitive.violet.opacity((scheme == .dark ? 0.16 : 0.07) * intensity))
                .frame(width: 400, height: 400)
                .blur(radius: 120)
                .offset(x: drift ? 170 : 210, y: drift ? 240 : 300)
                .animation(.easeInOut(duration: 19).repeatForever(autoreverses: true), value: drift)
        }
        // The circles are deliberately larger than any screen. Without pinning
        // the canvas to the proposal the ZStack reports their 460pt as its
        // ideal width, and every screen behind it gets laid out wider than the
        // display and centred — clipped on both edges.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { drift = true }
    }
}

// MARK: - Card surface
//
// The elevated floating fill: solid in both modes (never see-through), one
// soft drop shadow, and a hairline stroke.

struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = Metrics.space4
    var radius: CGFloat = Metrics.radiusCard
    var elevated: Bool = true
    @ViewBuilder var content: Content

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Palette.elevated)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
            }
            .shadow(
                color: .black.opacity(elevated ? (scheme == .dark ? 0.45 : 0.10) : 0),
                radius: elevated ? Metrics.shadowFloating.radius : 0,
                x: 0,
                y: elevated ? 6 : 0
            )
    }
}
