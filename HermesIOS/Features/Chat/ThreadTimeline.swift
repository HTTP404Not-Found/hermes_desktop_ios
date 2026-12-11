import SwiftUI

// MARK: - A5 conversation timeline

/// One rail tick: a user message the timeline can jump to (the desktop's
/// TimelineEntry, thread/timeline-data.ts).
struct TimelineEntry: Identifiable, Equatable {
    var id: String
    var rowID: Int?
    var preview: String
}

/// The pure half of the desktop's timeline: entries derive from user messages
/// only, previews collapse whitespace and truncate, and whole-message
/// background-process notifications stay out (PROCESS_NOTIFICATION_RE in
/// thread/content.ts).
enum TimelineData {
    static let previewMax = 120

    static func preview(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > previewMax else { return collapsed }
        let head = String(collapsed.prefix(previewMax - 1)).trimmingCharacters(in: .whitespaces)
        return head + "…"
    }

    static func entries(from turns: [HermesTurn]) -> [TimelineEntry] {
        turns.compactMap { turn in
            guard turn.role == .user else { return nil }
            let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            if text.hasPrefix("[IMPORTANT: Background process "), text.hasSuffix("]") {
                return nil
            }
            return TimelineEntry(id: turn.id, rowID: turn.rowID, preview: preview(text))
        }
    }
}

// MARK: - Position reporting

/// Collects the user rows' positions in the transcript's scroll space.
struct UserRowFramesKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Reports one row's frame in the transcript's coordinate space so the rail
/// can tell which message the reader is at — the anchor-preference shape of
/// the measurement the desktop takes from its own scroll listeners.
struct UserRowFrameReporter: ViewModifier {
    let turnID: String

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                Color.clear.preference(
                    key: UserRowFramesKey.self,
                    value: [turnID: geometry.frame(in: .named(ThreadScroll.space)).minY]
                )
            }
        }
    }
}

// MARK: - The rail

/// The right-edge conversation timeline (the desktop's TimelineRail): one tick
/// per user message, the active one highlighted, tap to jump, long-press for
/// the preview the desktop shows on hover. The rail is vertically centred and
/// capped at half the thread, like the desktop's overlay.
struct TimelineRailView: View {
    var entries: [TimelineEntry]
    var activeIndex: Int?
    var accent: Color
    var heightCap: CGFloat
    var onJump: (TimelineEntry) -> Void

    var body: some View {
        ScrollViewReader { railProxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        TimelineTickRow(
                            entry: entry,
                            active: index == activeIndex,
                            accent: accent,
                            onJump: { onJump(entry) }
                        )
                        .id(entry.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .onAppear { scrollToActive(railProxy) }
            .onChange(of: activeIndex) { _, _ in scrollToActive(railProxy) }
        }
        .frame(width: 22, height: railHeight)
    }

    /// min(entries x pitch, half the thread) — the desktop's
    /// min(entries * 0.4375rem, 50%).
    private var railHeight: CGFloat {
        let natural = CGFloat(entries.count) * 7
        return min(natural, max(heightCap, 56))
    }

    private func scrollToActive(_ proxy: ScrollViewProxy) {
        guard let activeIndex, entries.indices.contains(activeIndex) else { return }
        proxy.scrollTo(entries[activeIndex].id, anchor: .center)
    }
}

private struct TimelineTickRow: View {
    var entry: TimelineEntry
    var active: Bool
    var accent: Color
    var onJump: () -> Void

    var body: some View {
        Button(action: onJump) {
            HStack {
                Spacer(minLength: 0)
                Capsule()
                    .fill(active ? accent : Palette.textTertiary)
                    .frame(width: 8, height: 1)
                    .opacity(active ? 1 : 0.65)
            }
            .frame(height: 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.preview)
        .contextMenu {
            Button(entry.preview) {}
        }
    }
}
