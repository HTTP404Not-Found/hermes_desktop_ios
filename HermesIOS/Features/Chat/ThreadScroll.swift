import SwiftUI

/// How the transcript follows a streaming reply.
///
/// The desktop pins the transcript to the bottom while the agent writes and
/// releases the pin the moment the reader scrolls up
/// (`store/thread-scroll.ts`, `components/assistant-ui/thread/list.tsx`):
/// "follow while locked, escape on user scroll-up, re-lock at bottom".
/// The phone needs the same contract, because a reader who scrolls up to
/// re-read a paragraph must not be yanked back by the next token.
///
/// The desktop measures this in the browser — a threshold of 8 px from the
/// bottom, and a wider 64 px snap when a run begins. The phone measures the
/// same thing with a scroll offset, so the numbers are the same.
enum ThreadScroll {

    /// How close to the bottom still counts as "at the bottom".
    ///
    /// The desktop uses 8 px (`THREAD_SCROLL_STICKY_THRESHOLD_PX`): close
    /// enough that a finger resting near the bottom does not unpin the
    /// transcript.
    static let stickyThreshold: CGFloat = 8

    /// The wider window a fresh run snaps into.
    ///
    /// The desktop uses 64 px when a turn starts (`RUN_START_SNAP_THRESHOLD_PX`)
    /// so a reply that begins while the reader is near the bottom still
    /// pins itself.
    static let runStartSnapThreshold: CGFloat = 64

    /// The coordinate space the transcript's bottom marker is measured in.
    static let space = "hermes.thread"
}

/// How far the transcript is scrolled, measured at its top edge.
///
/// The top marker sits at the very start of the conversation, so its offset
/// inside the scroll's coordinate space is the scroll position itself: 0 at
/// the top, negative the further the reader has scrolled down.
///
/// Measuring the top rather than the bottom is deliberate. The bottom edge
/// moves when the conversation grows, which would look like the reader had
/// scrolled away; the top edge only moves when the reader scrolls.
struct ThreadTopOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// The transcript's total content height.
///
/// It changes when the conversation grows, which is how the reader's scroll
/// is told apart from a reply arriving.
struct ThreadContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// The transcript's visible height.
struct ThreadViewportHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// The composer's height on screen.
///
/// The desktop measures its composer and writes the height into a CSS variable
/// so the transcript's bottom clearance grows with it
/// (`app/chat/composer/hooks/use-composer-metrics.ts`). The phone gets the
/// same effect for free: the composer sits in a safe-area inset, so the
/// transcript's visible area shrinks as the composer grows. What the phone
/// still has to do is re-pin the transcript when that happens, so the reply
/// does not appear to jump away from the bottom.
struct ComposerHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
