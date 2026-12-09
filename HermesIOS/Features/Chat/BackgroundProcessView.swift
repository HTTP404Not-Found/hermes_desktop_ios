import SwiftUI

/// The quiet line that reports a background process finishing.
///
/// Ported from the desktop's `BackgroundResult`
/// (apps/desktop/src/components/assistant-ui/thread/system-message.tsx:29-73):
/// a scaffold row with a terminal glyph, the headline, and a disclosure that
/// opens the process's output in a monospaced log.
struct BackgroundProcessView: View {
    var process: HermesBackgroundProcess
    var accent: Color = Primitive.blue

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                output
            }
        }
    }

    // MARK: - Pieces

    /// The headline row: a terminal glyph, the title, and the disclosure.
    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 16, alignment: .center)

                Text(process.title)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(process.title)
        .accessibilityHint(isExpanded ? "收合背景程序輸出" : "展開背景程序輸出")
    }

    /// The process's output, in the monospaced log the desktop shows.
    private var output: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
                .overlay(Palette.separator)
            ScrollView {
                Text(process.report)
                    .font(Typo.monoSmall)
                    .foregroundStyle(process.isFailure ? Palette.badgeRed : Palette.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 260)
        }
        .padding(.bottom, 4)
    }
}
