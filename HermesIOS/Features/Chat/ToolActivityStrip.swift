import SwiftUI

/// The live strip under the transcript while a turn runs: what the agent is
/// doing right now.
struct ToolActivityStrip: View {
    var calls: [HermesToolCall]
    var reasoning: String
    var accent: Color = Primitive.blue

    private var activeCall: HermesToolCall? {
        calls.first { $0.state == .running } ?? calls.last
    }

    var body: some View {
        HStack(spacing: 10) {
            if let call = activeCall, call.state == .running {
                PulseBars(tint: accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ToolTitleModel.title(for: call.name, running: true))
                        .font(Typo.monoTitle)
                        .foregroundStyle(Palette.textPrimary)
                    Text("執行中…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            } else if !reasoning.isEmpty {
                PulseBars(tint: Palette.textTertiary)
                Text("思考中…")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                PulseBars(tint: accent)
                Text("回應中…")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }

            Spacer(minLength: 0)

            if calls.count > 1 {
                Text("\(calls.count) 個工具")
                    .font(Typo.micro)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.fill8)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }
}
