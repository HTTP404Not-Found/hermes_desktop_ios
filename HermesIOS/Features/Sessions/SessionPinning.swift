import Foundation
import Observation

// MARK: - The order of the pinned conversations

/// The order the reader gave the pinned conversations.
///
/// The desktop keeps the pin ids in localStorage
/// (apps/desktop/src/store/pinned-sessions.ts) and resolves them against the
/// rows the gateway sends
/// (apps/desktop/src/app/chat/sidebar/session-index.ts,
/// `resolvePinnedSessions`): the ids the reader ordered come first, then the
/// rows the server flags as pinned. A phone keeps the order in
/// `UserDefaults`; the membership still comes from the server's flag.
@Observable
final class SessionPinnedOrderStore {
    /// The copy the list reads.
    static let shared = SessionPinnedOrderStore()

    private static let key = "hermes.ios.sidebar.pinnedOrder"

    /// The conversations the reader has ordered.
    private(set) var orderIDs: [String]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        orderIDs = defaults.stringArray(forKey: Self.key) ?? []
    }

    /// A conversation pinned from the list joins the end of the order.
    ///
    /// The desktop inserts a new pin at the end of its list
    /// (apps/desktop/src/store/layout.ts, `pinSession`).
    func append(_ id: String) {
        guard !orderIDs.contains(id) else { return }
        orderIDs.append(id)
        defaults.set(orderIDs, forKey: Self.key)
    }

    /// A conversation unpinned leaves the order.
    ///
    /// The desktop drops it from its list
    /// (apps/desktop/src/store/layout.ts, `unpinSession`).
    func remove(_ id: String) {
        guard orderIDs.contains(id) else { return }
        orderIDs.removeAll { $0 == id }
        defaults.set(orderIDs, forKey: Self.key)
    }

    /// Apply a new order from a drag.
    ///
    /// The dragged list only holds the pins that resolve to a row on screen,
    /// so this is a permutation of a subset: the ids it names are re-slotted
    /// into the positions they already occupied, and a pin it does not
    /// mention (its row is not loaded) stays exactly where it was
    /// (apps/desktop/src/store/layout.ts, `setPinnedSessionOrder`).
    func applyReorder(_ ids: [String]) {
        var previous = orderIDs
        // A pin the local order does not know yet joins it first, so a drag
        // can place it. The desktop adopts a server-side pin into its local
        // set on the next reconcile (store/session-pin-sync.ts).
        for id in ids where !previous.contains(id) {
            previous.append(id)
        }

        let pinned = Set(previous)
        let moving = ids.filter { pinned.contains($0) }
        guard !moving.isEmpty else { return }

        let movingSet = Set(moving)
        var next = previous
        var cursor = 0
        for index in previous.indices where movingSet.contains(previous[index]) {
            next[index] = moving[cursor]
            cursor += 1
        }
        guard next != orderIDs else { return }
        orderIDs = next
        defaults.set(orderIDs, forKey: Self.key)
    }
}

// MARK: - The pinned block

/// The pinned block of the conversation list.
///
/// The desktop's sidebar keeps a standalone block at the top
/// (apps/desktop/src/app/chat/sidebar/index.tsx:1659-1685): the pinned
/// conversations live there and nowhere else, the block can be folded away,
/// and it never pages — however many conversations are pinned, they all
/// render.
enum SessionPinning {

    /// The key the folded-away state of the block is filed under.
    static let sectionKey = "pinned"

    /// The pinned conversations, in the reader's order.
    ///
    /// The local order is a UI hint, not the source of truth — the gateway's
    /// `pinned` flag is
    /// (apps/desktop/src/app/chat/sidebar/session-index.ts). A conversation
    /// the server does not flag as pinned is not pinned, even when the order
    /// still names it; the order only says which pinned conversation comes
    /// first.
    static func resolve(orderIDs: [String], items: [SessionListItem]) -> [SessionListItem] {
        let pinned = items.filter { $0.isPinned }
        guard !pinned.isEmpty else { return [] }

        let byID = Dictionary(pinned.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [SessionListItem] = []
        var seen = Set<String>()

        for id in orderIDs {
            guard let item = byID[id], seen.insert(item.id).inserted else { continue }
            out.append(item)
        }
        for item in pinned where seen.insert(item.id).inserted {
            out.append(item)
        }
        return out
    }
}
