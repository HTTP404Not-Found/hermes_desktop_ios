import Foundation
import Observation

// MARK: - Ranking

/// How the conversation list is ranked.
///
/// The desktop's sidebar ranks the rows it shows
/// (apps/desktop/src/app/chat/sidebar/filter-menu.tsx, `$sidebarOrdering`),
/// and the ranking lives above any one view, so it never changes what the
/// gateway sends — which matters here, because the same list is shared
/// with the chat drawer and the session picker.
///
/// The hand-picked order is the desktop's sixth mode
/// (apps/desktop/src/store/layout.ts, `SidebarOrdering`). It is not picked
/// from the menu but entered by dragging a row, so the menu only shows it
/// once it is in effect.
enum SessionOrdering: String, CaseIterable, Identifiable {
    case updated
    case created
    case status
    case tokens
    case cost
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .updated: return "最近活動"
        case .created: return "建立時間"
        case .status: return "執行狀態"
        case .tokens: return "詞元數"
        case .cost: return "花費"
        case .manual: return "手動"
        }
    }

    var systemImage: String {
        switch self {
        case .updated: return "clock"
        case .created: return "plus"
        case .status: return "pulse"
        case .tokens: return "number"
        case .cost: return "creditcard"
        case .manual: return "list.number"
        }
    }

    /// The rows in this order.
    ///
    /// "最近活動" is the order the rows already arrive in, so it does not
    /// re-rank them — the same as the desktop, where recency needs no rank.
    ///
    /// The hand-picked order does not rank here either: it decides the
    /// sequence inside a group, never the order of the groups themselves
    /// (apps/desktop/src/app/chat/sidebar/order.ts, `orderRowsWithinGroups`).
    func apply(_ items: [SessionListItem]) -> [SessionListItem] {
        switch self {
        case .updated, .manual:
            return items
        case .created:
            return items.sorted {
                ($0.session.startedAt ?? .distantPast) > ($1.session.startedAt ?? .distantPast)
            }
        case .status:
            return items.sorted { $0.status.rank < $1.status.rank }
        case .tokens:
            return items.sorted { $0.session.totalTokens > $1.session.totalTokens }
        case .cost:
            return items.sorted { $0.session.cost > $1.session.cost }
        }
    }
}

// MARK: - The preferences

/// The list's ranking, and the order the reader gave it.
///
/// The desktop keeps three things in localStorage
/// (apps/desktop/src/store/layout.ts:63-65): the sort key
/// (`hermes.desktop.sidebarSortKey`), the manual flag
/// (`hermes.desktop.sessionOrder.manual`) and the hand-picked sequence
/// (`hermes.desktop.sessionOrder`). A phone has no localStorage, so they
/// live in `UserDefaults` here.
@Observable
final class SessionOrderingStore {
    /// The copy the list reads.
    static let shared = SessionOrderingStore()

    private enum Key {
        static let sortKey = "hermes.ios.sidebar.sortKey"
        static let manual = "hermes.ios.sidebar.sessionOrder.manual"
        static let order = "hermes.ios.sidebar.sessionOrder"
    }

    /// The sort key the reader picked.
    private(set) var sortKey: SessionOrdering

    /// Whether the list follows the reader's own order.
    private(set) var isManual: Bool

    /// The reader's own order of the conversations.
    private(set) var orderIDs: [String]

    @ObservationIgnored private let defaults: UserDefaults

    /// The ranking the list is under.
    ///
    /// A hand-dragged order outranks any sort key — dragging IS how the
    /// desktop picks manual, so the menu reflects that rather than offering
    /// another way to say it (apps/desktop/src/store/layout.ts:388-391).
    var ordering: SessionOrdering { isManual ? .manual : sortKey }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sortKey = SessionOrdering(rawValue: defaults.string(forKey: Key.sortKey) ?? "") ?? .updated
        isManual = defaults.object(forKey: Key.manual) as? Bool ?? false
        orderIDs = defaults.stringArray(forKey: Key.order) ?? []
    }

    /// Pick a ranking.
    ///
    /// Picking a sort key is the only way back out of a hand-dragged order, so
    /// it drops the saved sequence as well as the flag
    /// (apps/desktop/src/store/layout.ts:883-895).
    func select(_ ordering: SessionOrdering) {
        if ordering == .manual {
            isManual = true
            defaults.set(true, forKey: Key.manual)
            return
        }

        isManual = false
        orderIDs = []
        defaults.set(false, forKey: Key.manual)
        defaults.set([], forKey: Key.order)
        sortKey = ordering
        defaults.set(ordering.rawValue, forKey: Key.sortKey)
    }

    /// Record the order the reader dragged out.
    ///
    /// The desktop writes both the flag and the sequence when a drag lands
    /// (apps/desktop/src/app/chat/sidebar/index.tsx:1447-1450).
    func setManualOrder(_ ids: [String]) {
        isManual = true
        orderIDs = ids
        defaults.set(true, forKey: Key.manual)
        defaults.set(ids, forKey: Key.order)
    }

    /// Keep the saved order in step with what is on screen.
    ///
    /// The desktop reconciles the saved order on every render
    /// (apps/desktop/src/app/chat/sidebar/index.tsx:673-693): a conversation
    /// created since the last reconcile stays on top of the hand-picked list,
    /// and a saved order whose conversations are all gone turns the manual
    /// mode off.
    func reconcile(against currentIDs: [String]) {
        guard isManual else { return }
        let next = SessionManualOrder.reconcile(
            currentIDs: currentIDs,
            savedIDs: orderIDs,
            isManual: isManual
        )
        guard !next.isEmpty else {
            isManual = false
            defaults.set(false, forKey: Key.manual)
            return
        }
        guard next != orderIDs else { return }
        orderIDs = next
        defaults.set(next, forKey: Key.order)
    }

    /// Back to the ranking the list ships with.
    ///
    /// The desktop's reset drops the hand-picked order along with the sort
    /// key (apps/desktop/src/store/layout.ts, `resetSidebarView`).
    func reset() {
        select(.updated)
    }
}

// MARK: - The arithmetic

/// The arithmetic behind the reader's own order.
///
/// The desktop keeps it in `app/chat/sidebar/order.ts`; the phone needs the
/// same two rules — a conversation created since the last reconcile stays on
/// top, and the order decides the sequence inside a group, never across the
/// dividers.
enum SessionManualOrder {

    /// The saved order, reconciled against what is on screen.
    ///
    /// The desktop's `resolveManualSessionOrderIds`
    /// (apps/desktop/src/app/chat/sidebar/order.ts:45-57): an id the saved
    /// order does not know about but that arrives ahead of everything it
    /// knows is genuinely newer and must not sink, one that only shows up
    /// when an older page loads sinks below the hand-picked list, and a saved
    /// order whose conversations are all gone clears the mode.
    static func reconcile(currentIDs: [String], savedIDs: [String], isManual: Bool) -> [String] {
        guard isManual, !currentIDs.isEmpty, !savedIDs.isEmpty else { return [] }

        let current = Set(currentIDs)
        var seen = Set<String>()
        let uniqueCurrent = currentIDs.filter { seen.insert($0).inserted }
        seen = Set<String>()
        let kept = savedIDs.filter { current.contains($0) && seen.insert($0).inserted }
        guard !kept.isEmpty else { return [] }

        let keptSet = Set(kept)
        let firstKept = uniqueCurrent.firstIndex { keptSet.contains($0) } ?? -1
        var newer: [String] = []
        var older: [String] = []
        for (index, id) in uniqueCurrent.enumerated() {
            if keptSet.contains(id) { continue }
            if firstKept >= 0, index < firstKept {
                newer.append(id)
            } else {
                older.append(id)
            }
        }
        return newer + kept + older
    }

    /// The rows of one group, in the reader's own order.
    ///
    /// The desktop applies the hand-picked order WITHIN each chronological
    /// group, never across them
    /// (apps/desktop/src/app/chat/sidebar/order.ts:143-225): the calendar
    /// buckets stay exactly where recency put them, and the order only
    /// decides the sequence of the rows inside one. The rows the order names
    /// are re-slotted into the positions they already occupied, so a row the
    /// order does not name keeps the slot recency gave it.
    static func orderWithinGroup(_ items: [SessionListItem], savedIDs: [String]) -> [SessionListItem] {
        guard !savedIDs.isEmpty, !items.isEmpty else { return items }

        var rank: [String: Int] = [:]
        for (index, id) in savedIDs.enumerated() where rank[id] == nil {
            rank[id] = index
        }

        let slots = items.indices.filter { rank[items[$0].id] != nil }
        guard slots.count > 1 else { return items }

        let byRank = slots.sorted { (rank[items[$0].id] ?? 0) < (rank[items[$1].id] ?? 0) }
        guard byRank != slots else { return items }

        var out = items
        for (position, slot) in slots.enumerated() {
            out[slot] = items[byRank[position]]
        }
        return out
    }
}
