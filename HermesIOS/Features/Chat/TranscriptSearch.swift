import Foundation
import SwiftUI

/// Find inside the conversation being read.
///
/// The desktop's find-in-page searches the chat surface the reader is on —
/// the live transcript, not every conversation the app keeps mounted
/// (apps/desktop/src/lib/find-in-page-scope.ts). The phone's scope is the
/// open conversation, and the unit of a match is the turn: the desktop walks
/// text nodes, the phone walks bubbles.
///
/// The desktop also re-wraps its highlights when the transcript re-renders
/// under it, so a streamed reply does not throw the reader's place away.
/// Here the match list is derived from the turns themselves and the reader's
/// place is the turn's id, so the same thing holds.
@Observable
final class TranscriptSearch {
    /// The words the reader is looking for.
    var query = ""
    /// Whether the find bar is on screen.
    var isOpen = false {
        didSet {
            guard !isOpen else { return }
            query = ""
            matchIDs = []
            activeIndex = 0
        }
    }
    /// The turns that hold the words, in reading order.
    private(set) var matchIDs: [String] = []
    /// Which match the reader is standing on.
    private(set) var activeIndex = 0

    /// How many turns hold the words.
    var count: Int { matchIDs.count }

    /// The turn the reader is on — the one the transcript scrolls to.
    var activeTurnID: String? {
        matchIDs.indices.contains(activeIndex) ? matchIDs[activeIndex] : nil
    }

    /// Look the words up in the turns, keeping the reader's place when the
    /// turn it was on still matches.
    func refresh(in turns: [HermesTurn]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            matchIDs = []
            activeIndex = 0
            return
        }
        let standing = activeTurnID
        matchIDs = turns.filter { $0.text.localizedCaseInsensitiveContains(trimmed) }.map(\.id)
        if let standing, let index = matchIDs.firstIndex(of: standing) {
            activeIndex = index
        } else {
            activeIndex = matchIDs.isEmpty ? 0 : min(activeIndex, matchIDs.count - 1)
        }
    }

    /// Move to the next (or previous) match and hand back the turn to show.
    @discardableResult
    func step(_ delta: Int) -> String? {
        guard !matchIDs.isEmpty else { return nil }
        activeIndex = (activeIndex + delta + matchIDs.count) % matchIDs.count
        return matchIDs[activeIndex]
    }

    /// Does this turn hold the words?
    func isMatch(_ turn: HermesTurn) -> Bool {
        matchIDs.contains(turn.id)
    }

    /// Is this turn the one the reader is standing on?
    func isActive(_ turn: HermesTurn) -> Bool {
        activeTurnID == turn.id
    }
}

/// The find bar the reader types into.
///
/// The desktop's bar counts the matches and steps with Enter or ⌘G
/// (apps/desktop/src/store/find-in-page.ts). A thumb cannot press Enter, so
/// the phone gets the same two buttons.
struct TranscriptSearchBar: View {
    @Bindable var search: TranscriptSearch
    var accent: Color
    /// The rest of the conversation is still being pulled in; the search
    /// waits for it.
    var isLoading: Bool
    var onStep: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
            TextField("在這場對話裡搜尋", text: $search.query)
                .font(Typo.field)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if isLoading {
                ProgressView().controlSize(.small)
            } else if !search.query.isEmpty {
                Text(search.count > 0 ? "\(search.activeIndex + 1)/\(search.count)" : "無結果")
                    .font(Typo.micro)
                    .foregroundStyle(search.count > 0 ? Palette.textSecondary : Palette.textTertiary)
                stepButton("chevron.up", delta: -1, label: "上一個")
                stepButton("chevron.down", delta: 1, label: "下一個")
            }
            Button {
                search.isOpen = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("關閉搜尋")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            Rectangle().fill(Palette.stage)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: Metrics.hairline)
        }
    }

    private func stepButton(_ symbol: String, delta: Int, label: String) -> some View {
        Button {
            onStep(delta)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 26, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(search.count == 0)
        .accessibilityLabel(label)
    }
}
