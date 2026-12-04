import SwiftUI

// MARK: - Layout

/// Shared geometry for the chat surfaces.
///
/// The desktop shows these surfaces as popovers anchored to the composer; on a
/// phone they are sheets, so they all share one inset and one card rhythm.
enum ChatSurfaceLayout {
    /// The horizontal inset every sheet body uses.
    static let gutter: CGFloat = 16
    /// The vertical rhythm between the blocks inside a sheet.
    static let block: CGFloat = 16
}

// MARK: - Scaffold

/// A navigation bar, a scrolling body and an optional sticky action bar.
///
/// Every chat sheet is the same shape on a phone: a title you can read at a
/// glance, the content, and the decisions pinned to the bottom where the thumb
/// already is.
struct ChatSheetScaffold<Content: View, Footer: View>: View {
    var title: String
    var subtitle: String?
    var accent: Color = Primitive.blue
    var closeTitle: String = "關閉"
    var onClose: (() -> Void)?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        subtitle: String? = nil,
        accent: Color = Primitive.blue,
        closeTitle: String = "關閉",
        onClose: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.subtitle = subtitle
        self.accent = accent
        self.closeTitle = closeTitle
        self.onClose = onClose
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ChatSurfaceLayout.block) {
                    if let subtitle {
                        Text(subtitle)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    content
                }
                .padding(.horizontal, ChatSurfaceLayout.gutter)
                .padding(.vertical, Metrics.space4)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(closeTitle) { close() }
                        .font(Typo.ui)
                }
            }
        }
    }

    private func close() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }
}

extension ChatSheetScaffold where Footer == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        accent: Color = Primitive.blue,
        closeTitle: String = "關閉",
        onClose: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            accent: accent,
            closeTitle: closeTitle,
            onClose: onClose,
            content: content,
            footer: { EmptyView() }
        )
    }
}

// MARK: - Footer

/// The sticky bar at the bottom of a sheet, where the decisions live.
struct ChatSheetFooter<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 10) {
            content
        }
        .padding(.horizontal, ChatSurfaceLayout.gutter)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            Palette.stage.opacity(0.96).ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: Metrics.hairline)
        }
    }
}

// MARK: - Status row

/// A status row: a leading icon, a title and subtitle, and a trailing action.
///
/// The desktop's status stack is a list of exactly these, so the phone keeps
/// one row shape across todos, subagents, session controls and previews.
struct ChatStatusRow<Trailing: View>: View {
    var systemImage: String
    var title: String
    var subtitle: String?
    var tint: Color = Primitive.blue
    var isBusy: Bool = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                IconTile(systemImage: systemImage, colors: [tint, tint.opacity(0.62)], size: 30)
                if isBusy {
                    Circle()
                        .fill(Palette.live)
                        .frame(width: 9, height: 9)
                        .overlay { Circle().stroke(Palette.stage, lineWidth: 1.5) }
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 6)
            trailing
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

extension ChatStatusRow where Trailing == EmptyView {
    init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        tint: Color = Primitive.blue,
        isBusy: Bool = false
    ) {
        self.init(
            systemImage: systemImage,
            title: title,
            subtitle: subtitle,
            tint: tint,
            isBusy: isBusy,
            trailing: { EmptyView() }
        )
    }
}

// MARK: - Monospace lines

/// A sunken block of monospace lines — command lines, file paths, transcripts.
///
/// Each line carries its own glyph so a mixed list of commands and paths still
/// reads at a glance.
struct ChatCodeLines: View {
    struct Line: Identifiable {
        var id = UUID().uuidString
        var symbol: String?
        var text: String
    }

    var lines: [Line]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines) { line in
                HStack(alignment: .top, spacing: 7) {
                    if let symbol = line.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                            .frame(width: 13)
                    }
                    Text(line.text)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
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
