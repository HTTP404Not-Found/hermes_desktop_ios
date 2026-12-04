import SwiftUI

// MARK: - Brand mark

/// The wordmark: "Hermes" in Oswald Light over a mono "// NOUS RESEARCH"
/// caption. Brand marks are never translated.
struct BrandMark: View {
    var size: CGFloat = 26
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Hermes")
                .font(.custom(HermesFont.display, size: size).weight(.light))
                .tracking(1.2)
                .foregroundStyle(Palette.textPrimary)
            if !compact {
                Text("// NOUS RESEARCH")
                    .font(.custom(HermesFont.mono, size: size * 0.32).weight(.regular))
                    .tracking(1.6)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }
}

// MARK: - Buttons

/// Primary action button. Brand fill, ink from the accent, press-in scale.
struct PrimaryButton: View {
    var title: String
    var systemImage: String?
    var accent: Color = Primitive.blue
    var isLoading: Bool = false
    var isEnabled: Bool = true
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView().controlSize(.small).tint(.white)
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title).font(Typo.ui)
            }
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(isEnabled ? AnyShapeStyle(accent) : AnyShapeStyle(Palette.separatorStrong))
            }
            .opacity(isEnabled ? 1 : Metrics.disabledOpacity)
            .scaleEffect(pressed && isEnabled ? 0.975 : 1)
            .animation(
                reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72),
                value: pressed
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || isLoading)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in pressed = false }
        )
    }
}

/// Secondary action — a neutral fill with the ink at full strength.
struct SecondaryButton: View {
    var title: String
    var systemImage: String?
    var role: Role = .neutral
    var action: () -> Void

    enum Role { case neutral, destructive }

    @State private var pressed = false

    private var tint: Color {
        role == .destructive ? Palette.danger : Palette.textPrimary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                }
                Text(title).font(Typo.ui).fontWeight(.semibold)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(tint.opacity(0.08))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(tint.opacity(0.20), lineWidth: Metrics.hairline)
            }
            .scaleEffect(pressed ? 0.975 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: pressed)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in pressed = false }
        )
    }
}

// MARK: - Icon tile

/// Rounded-square gradient icon.
struct IconTile: View {
    var systemImage: String
    var colors: [Color] = [Primitive.blue, Primitive.violet]
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

// MARK: - Pills & chips

struct TagPill: View {
    var text: String
    var systemImage: String?
    var tint: Color = Palette.textSecondary

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
            }
            Text(text).font(Typo.chip)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                .fill(tint.opacity(0.12))
        }
    }
}

/// The uppercase DEFAULT / RUNNING / EMPTY chip.
struct StatusChip: View {
    enum Kind {
        case defaultChip, running, empty, warning, danger

        var tint: Color {
            switch self {
            case .defaultChip: return Primitive.blue
            case .running: return Primitive.greenDeep
            case .empty: return Palette.textTertiary
            case .warning: return Palette.badgeAmber
            case .danger: return Palette.badgeRed
            }
        }
    }

    var text: String
    var kind: Kind = .defaultChip

    var body: some View {
        Text(text)
            .font(Typo.chip)
            .textCase(.uppercase)
            .tracking(0.4)
            .foregroundStyle(kind.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                    .fill(kind.tint.opacity(0.12))
            }
    }
}

/// Selectable filter chip used on list screens.
struct FilterChip: View {
    var title: String
    var isSelected: Bool
    var accent: Color = Primitive.blue
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.ui).fontWeight(.medium)
                .foregroundStyle(isSelected ? Color.white : Palette.textSecondary)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(Palette.elevated))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: Metrics.radiusChip, style: .continuous)
                        .strokeBorder(isSelected ? Color.clear : Palette.separator, lineWidth: Metrics.hairline)
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Section header

struct SectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).sectionLabel()
                if let subtitle {
                    Text(subtitle)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

// MARK: - Rows

/// Standard list row: leading icon tile, title + optional subtitle, accessory.
struct SettingsRow<Trailing: View>: View {
    var systemImage: String?
    var title: String
    var subtitle: String?
    var tint: Color = Primitive.blue
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                IconTile(systemImage: systemImage, colors: [tint, tint.opacity(0.6)], size: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 6)
            trailing
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(systemImage: String? = nil, title: String, subtitle: String? = nil, tint: Color = Primitive.blue) {
        self.init(systemImage: systemImage, title: title, subtitle: subtitle, tint: tint, trailing: { EmptyView() })
    }
}

/// Key/value line for detail panels.
struct KeyValueRow: View {
    var key: String
    var value: String
    var mono: Bool = false
    var tint: Color = Palette.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key)
                .font(Typo.ui)
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? Typo.monoSmall : Typo.ui).fontWeight(.medium)
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - Avatar

struct InitialsAvatar: View {
    var name: String
    var size: CGFloat = 34
    var seed: UInt64

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first }.map(String.init)
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }

    private var hue: Double { Double(seed % 360) / 360 }

    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [
                        Color(hue: hue, saturation: 0.62, brightness: 0.86),
                        Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.70, brightness: 0.60),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay {
                Text(initials)
                    .font(.custom(HermesFont.body, size: size * 0.36).weight(.semibold))
                    .foregroundStyle(.white)
            }
    }
}

// MARK: - Status

struct StatusDot: View {
    var color: Color
    var isPulsing: Bool = false

    @State private var on = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .overlay {
                if isPulsing {
                    Circle()
                        .stroke(color.opacity(0.5), lineWidth: 1.5)
                        .scaleEffect(on ? 2.1 : 1)
                        .opacity(on ? 0 : 1)
                        .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: on)
                }
            }
            .onAppear { on = true }
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    var systemImage: String
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Primitive.blue.opacity(0.16), Primitive.violet.opacity(0.14)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                Image(systemName: systemImage)
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Primitive.blue)
            }
            VStack(spacing: 5) {
                Text(title)
                    .font(Typo.displaySM)
                    .foregroundStyle(Palette.textPrimary)
                Text(message)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(Typo.ui).fontWeight(.semibold)
                    .foregroundStyle(Primitive.blue)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

// MARK: - Progress

struct ProgressRing: View {
    var progress: Double
    var lineWidth: CGFloat = 5
    var tint: Color = Primitive.blue
    var label: String?

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.separator, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.6, dampingFraction: 0.85), value: progress)
            if let label {
                Text(label)
                    .font(.custom(HermesFont.body, size: 13).weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
            }
        }
    }
}

/// Indeterminate "agent is working" indicator.
struct PulseBars: View {
    var tint: Color = Primitive.blue
    @State private var phase: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(tint)
                    .frame(width: 3, height: 12)
                    .scaleEffect(y: height(index))
                    .animation(
                        .easeInOut(duration: 0.55).repeatForever(autoreverses: true),
                        value: phase
                    )
            }
        }
        .frame(height: 14)
        .onAppear { phase = true }
    }

    private func height(_ index: Int) -> CGFloat {
        let values: [CGFloat] = [0.35, 1.0, 0.62]
        return values[index]
    }
}

// MARK: - Search field

struct SearchField: View {
    @Binding var text: String
    var placeholder: String = "搜尋"

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.textTertiary)
            TextField(placeholder, text: $text)
                .font(Typo.field)
                .foregroundStyle(Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.textTertiary)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.sunken)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }
}

// MARK: - Banners

struct InlineBanner: View {
    enum Kind {
        case info, warning, error, success

        var tint: Color {
            switch self {
            case .info: return Primitive.blue
            case .warning: return Palette.badgeAmber
            case .error: return Palette.badgeRed
            case .success: return Palette.badgeGreen
            }
        }

        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            case .success: return "checkmark.circle.fill"
            }
        }
    }

    var kind: Kind
    var title: String
    var message: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.system(size: 14))
                .foregroundStyle(kind.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.ui).fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                if let message {
                    Text(message)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(kind.tint.opacity(0.10))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(kind.tint.opacity(0.25), lineWidth: Metrics.hairline)
        }
    }
}

// MARK: - Code block

struct CodeBlock: View {
    var code: String
    var language: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(code)
                .font(Typo.mono)
                .foregroundStyle(Palette.textPrimary)
                .textSelection(.enabled)
                .padding(11)
        }
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.sunken)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }
}
