import Foundation
import Observation

// 本機的「背景完成」標記。
//
// 桌面版的未讀有兩個光源（apps/desktop/src/store/session-dot-state.ts:18-21）：
// 一個是執行期的暫態標記（一輪在背景跑完、而那個視窗沒在看它，
// $unreadFinishedSessionIds），另一個是後端推導出的水位（row.unread，會留著、
// 每個畫面都看得到）。手機版既有的是水位（閘道器由 last_read_at 推導），
// 這裡補的是暫態那一半的本機版。
//
// 桌面版的暫態標記是記憶體裡的 atom（apps/desktop/src/store/session.ts:1594），
// 持久化的是另一份 explicit markers（apps/desktop/src/store/session-unread.ts:82-85，
// 依設定檔分桶的 `hermes.desktop.unreadFinishedSessions`）。手機沒有 localStorage，
// 標記住在 UserDefaults，一樣依設定檔分桶。

// MARK: - The store

/// 記住「哪一場對話在 App 離開前景時還在跑、回來時已經閒置」。
///
/// 桌面版的點亮點是 busy→idle 的即時邊沿
/// （apps/desktop/src/store/session-states.ts:806-830）：一輪在其他對話結束時，
/// 那個視窗沒在看它，那一列就亮起來。手機沒有跨對話的即時狀態（閘道器的列只說
/// 這一場現在還在不在跑），所以邊沿落在前景與背景的交界：離開前景時記住正在跑
/// 的那些，回來時重讀清單、比較哪些已經閒置。
///
/// 正在讀的那一場不算（桌面版的 focused 對話同樣不算，
/// apps/desktop/src/store/session-states.ts:857）。
@Observable
final class SessionFinishedUnreadStore {
    /// 每一個對話清單都讀同一份。
    static let shared = SessionFinishedUnreadStore()

    /// 標記存放的鍵。
    private static let key = "hermes.ios.sessions.finishedUnread"

    /// 一個設定檔最多留幾個標記。
    ///
    /// 桌面版對同一份紀錄設了這個上限、最後丟掉最舊的
    /// （apps/desktop/src/store/session-unread.ts:153，MARKERS_CAP）：
    /// 對話已經不在的標記看不見卻永遠留著。
    private static let markersCap = 200

    /// 背景完成的對話，依設定檔分桶。
    ///
    /// 分桶的理由與桌面版相同（apps/desktop/src/store/session-unread.ts:44-52）：
    /// 對話代號是呼叫端給的，每個設定檔的後端各是一個命名空間，同一個代號可以
    /// 在兩個設定檔各有一場；不分桶就會讓一個設定檔的標記畫到另一個的列上。
    private(set) var finished: [String: [String]]

    /// App 離開前景時正在跑的對話（對話代號 → 設定檔鍵）。
    @ObservationIgnored private var running: [String: String]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        finished = Self.readMarkers(defaults)
        running = [:]
    }

    // MARK: - Reading

    /// 這一場對話有沒有本機標記。
    ///
    /// 標記放在這一列自己的設定檔桶裡（桌面版同一個分桶規則），
    /// 所以另一個設定檔的同名對話不會被這裡的標記畫到。
    func isMarked(_ session: SessionInfo) -> Bool {
        let bucket = finished[SessionFilterStore.profileKey(for: session)] ?? []
        return bucket.contains(session.id)
    }

    // MARK: - The background edge

    /// 記住 App 離開前景時正在跑的那些對話。
    ///
    /// 「正在跑」是閘道器自己說的（列上的 is_active，手機版的 `.busy` 態
    /// 讀的就是它，HermesIOS/Features/Sessions/SessionSupport.swift:46-47）。
    func noteRunning(sessions: [SessionInfo]) {
        running = sessions.reduce(into: [:]) { map, session in
            guard session.isActive == true else { return }
            map[session.id] = SessionFilterStore.profileKey(for: session)
        }
    }

    /// 把「本來在跑、現在閒置」的對話標成背景完成。
    ///
    /// 正在讀的那一場不算（讀者正看著它，桌面版的 focused 對話同樣不算，
    /// apps/desktop/src/store/session-states.ts:857）。已經不在清單裡的對話也不算：
    /// 沒有列就沒有東西可點亮。
    func reconcile(sessions: [SessionInfo], currentSessionID: String?) {
        let snapshot = running
        running = [:]
        guard !snapshot.isEmpty else { return }

        var next = finished
        for (id, profile) in snapshot {
            guard let row = sessions.first(where: { $0.id == id }) else { continue }
            // 還在跑：這一輪沒有結束。
            guard row.isActive != true else { continue }
            // 正在讀的那一場不算。
            guard row.id != currentSessionID else { continue }
            var bucket = next[profile] ?? []
            guard !bucket.contains(id) else { continue }
            bucket.append(id)
            if bucket.count > Self.markersCap {
                bucket.removeFirst(bucket.count - Self.markersCap)
            }
            next[profile] = bucket
        }
        apply(next)
    }

    // MARK: - Clearing

    /// 讀者打開了這一場對話：答案已經在畫面上，標記就退休
    /// （桌面版開啟對話時會撤掉該列的 explicit marker，
    /// apps/desktop/src/store/session-unread.ts:393-415）。
    func clear(session: SessionInfo) {
        let profile = SessionFilterStore.profileKey(for: session)
        guard var bucket = finished[profile] else { return }
        bucket.removeAll { $0 == session.id }
        if bucket.isEmpty {
            finished.removeValue(forKey: profile)
        } else {
            finished[profile] = bucket
        }
        defaults.set(finished, forKey: Self.key)
    }

    /// 清掉一場對話的標記（只知道對話代號時用）。
    ///
    /// 同一個代號在不同設定檔可能各有一場對話，所以先從列找出它屬於哪個設定檔、
    /// 只清那一桶（桌面版同樣分桶，apps/desktop/src/store/session-unread.ts:44-52）。
    /// 列已經不在（還沒載入或已被刪除）時，才把每個桶裡的同名代號都清掉。
    func clear(sessionID: String, sessions: [SessionInfo]) {
        if let session = sessions.first(where: { $0.id == sessionID }) {
            clear(session: session)
            return
        }
        var next = finished
        for (profile, bucket) in finished {
            let kept = bucket.filter { $0 != sessionID }
            if kept.isEmpty {
                next.removeValue(forKey: profile)
            } else {
                next[profile] = kept
            }
        }
        apply(next)
    }

    /// 「全部標為已讀」：清掉這些對話的本機標記。
    ///
    /// 桌面版的「全部標為已讀」會撤掉每一列看得到的標記
    /// （apps/desktop/src/store/session-unread.ts:458-463，ackAllSessionsRead），
    /// 沒被載入的列維持原狀——沒看過的對話仍然是未讀的。
    func clearAll(sessions: [SessionInfo]) {
        guard !finished.isEmpty else { return }
        var next = finished
        for session in sessions {
            let profile = SessionFilterStore.profileKey(for: session)
            guard var bucket = next[profile] else { continue }
            bucket.removeAll { $0 == session.id }
            if bucket.isEmpty {
                next.removeValue(forKey: profile)
            } else {
                next[profile] = bucket
            }
        }
        apply(next)
    }

    // MARK: - Storage

    private func apply(_ markers: [String: [String]]) {
        finished = markers
        defaults.set(markers, forKey: Self.key)
    }

    private static func readMarkers(_ defaults: UserDefaults) -> [String: [String]] {
        let stored = defaults.dictionary(forKey: key) ?? [:]
        var next: [String: [String]] = [:]
        for (profile, value) in stored {
            guard let ids = value as? [String], !ids.isEmpty else { continue }
            next[profile] = ids
        }
        return next
    }
}
