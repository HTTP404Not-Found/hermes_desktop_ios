import Foundation
import Observation
import SwiftUI

// MARK: - B6 sticky prompt

/// Whether the user's prompts hold at the top of the transcript while the
/// rest scrolls under them (the desktop's prompt pin, store/prompt-pin.ts).
/// Pinned by default there — only an explicit "false" unpins — so this
/// follows the same default.
@Observable
final class PromptPinState {
    private(set) var pinned: Bool

    private enum Keys {
        static let pinned = "hermes.promptPinned"
    }

    init() {
        pinned = UserDefaults.standard.object(forKey: Keys.pinned) as? Bool ?? true
    }

    func setPinned(_ value: Bool) {
        pinned = value
        UserDefaults.standard.set(value, forKey: Keys.pinned)
    }

    func toggle() {
        setPinned(!pinned)
    }
}

/// The prompt held at the top of the transcript. The desktop keeps the real
/// bubble there with a sticky position and clips whatever it covers; the
/// phone has no sticky position, so the prompt is shown as a bar over the
/// transcript and the rows pass under it.
struct PinnedPromptBar: View {
    var text: String
    var accent: Color
    var onUnpin: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 4) {
                Text(text)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                            .fill(accent.opacity(0.14))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                            .strokeBorder(accent.opacity(0.22), lineWidth: Metrics.hairline)
                    }
            }

            Spacer(minLength: 0)

            Button(action: onUnpin) {
                Image(systemName: "pin.slash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消固定提示")
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, 6)
        .background {
            // Opaque, so the rows that scroll past are covered instead of
            // showing through — the desktop's clip does the same job.
            Rectangle()
                .fill(Palette.canvas)
                .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: Metrics.hairline)
        }
    }
}
