import Foundation
import Observation

// MARK: - Row fields

/// The readouts a conversation row can carry.
///
/// The desktop calls them row metadata and offers six of them
/// (apps/desktop/src/store/layout.ts, `SidebarRowMeta`).
enum SessionRowField: String, CaseIterable, Identifiable, Hashable {
    case cost
    case pr
    case preview
    case profile
    case tokens
    case updated

    var id: String { rawValue }

    /// The order the desktop's menu lists them in
    /// (apps/desktop/src/app/chat/sidebar/filter-menu.tsx, `ROW_META`).
    static let menuOrder: [SessionRowField] = [.updated, .preview, .tokens, .cost, .pr, .profile]

    var title: String {
        switch self {
        case .cost: return "費用"
        case .pr: return "PR"
        case .preview: return "預覽"
        case .profile: return "設定檔"
        case .tokens: return "詞元數"
        case .updated: return "已更新"
        }
    }

    var systemImage: String {
        switch self {
        case .cost: return "creditcard"
        case .pr: return "arrow.triangle.pull"
        case .preview: return "text.bubble"
        case .profile: return "person"
        case .tokens: return "number"
        case .updated: return "clock"
        }
    }
}

// MARK: - Status buckets

/// The buckets the status filter narrows the list by.
///
/// The desktop has five (apps/desktop/src/store/session-dot-state.ts,
/// `SessionStatusBucket`).
enum SessionStatusBucket: String, CaseIterable, Identifiable, Hashable {
    case needsInput = "needs-input"
    case working
    case unread
    case draft
    case idle

    var id: String { rawValue }

    /// The buckets the phone can actually decide.
    ///
    /// `needs-input` asks whether a turn is blocked on an answer, and the
    /// gateway's conversation row does not carry that field — a phone only
    /// knows the prompts waiting on its own connection. A bucket nothing can
    /// land in would hide every conversation, so it stays out of the menu
    /// instead of pretending to be a filter.
    static let selectable: [SessionStatusBucket] = [.working, .unread, .draft, .idle]

    var title: String {
        switch self {
        case .needsInput: return "需要輸入"
        // The desktop's own Traditional Chinese wording for this bucket
        // (i18n/zh-hant_chrome.ts, `sidebar.filter.working`): 「運作中」.
        // The app says 「執行中」 for a running process elsewhere; the
        // sidebar's buckets keep the desktop's word.
        case .working: return "運作中"
        case .unread: return "未讀"
        case .draft: return "草稿"
        case .idle: return "閒置"
        }
    }

    var systemImage: String {
        switch self {
        case .needsInput: return "questionmark.bubble"
        case .working: return "bolt.horizontal"
        case .unread: return "circle.fill"
        case .draft: return "square.and.pencil"
        case .idle: return "circle"
        }
    }

    /// Which bucket a conversation falls in.
    ///
    /// The desktop resolves one dot state per conversation and folds it into
    /// a bucket (`sessionStatusBucket`): a blocked prompt outranks a running
    /// turn, which outranks an unread row. The phone's row carries the same
    /// signals in the same order, and a conversation that failed keeps the
    /// desktop's reading — the desktop has no error dot, so an unclaimed row
    /// is an idle one.
    static func bucket(for item: SessionListItem, currentSessionID: String?) -> SessionStatusBucket {
        switch item.status {
        case .busy:
            return .working
        case .attention:
            return .unread
        case .error, .idle:
            // The desktop's draft is the conversation that is open but has
            // never been sent to (store/session-states.ts, `$draftSessionIds`),
            // and it is the weakest of the states. A listed conversation with
            // no messages is idle, not a draft.
            if let currentSessionID,
               item.session.id == currentSessionID,
               (item.session.messageCount ?? 0) == 0 {
                return .draft
            }
            return .idle
        }
    }
}

// MARK: - The preferences

/// The filter and view preferences of the conversation list.
///
/// The desktop keeps these in its sidebar store and writes them to
/// localStorage (apps/desktop/src/store/layout.ts); a phone has no
/// localStorage, so they live in `UserDefaults` here. Both conversation
/// lists read the same copy, the way the desktop's one sidebar does.
@Observable
final class SessionFilterStore {
    /// The copy both lists share.
    static let shared = SessionFilterStore()

    /// The key the conversations that belong to no project file under.
    static let noProjectKey = "__no_project__"
    /// The key the conversations that ran on the default profile file under.
    static let defaultProfileKey = "__default_profile__"

    /// The readouts the desktop's rows carry as they ship
    /// (apps/desktop/src/store/layout.ts, `SIDEBAR_DEFAULT_ROW_META`).
    static let defaultRowFields: Set<SessionRowField> = [.preview, .updated]

    private enum Key {
        static let rowFields = "hermes.ios.sidebar.rowFields"
        static let statusBuckets = "hermes.ios.sidebar.statusBuckets"
        static let prBuckets = "hermes.ios.sidebar.prBuckets"
        static let projectFilter = "hermes.ios.sidebar.projectFilter"
        static let profileFilter = "hermes.ios.sidebar.profileFilter"
        static let showAllSessions = "hermes.ios.sidebar.showAllSessions"
        static let showArchived = "hermes.ios.sidebar.showArchived"
        static let cardRows = "hermes.ios.sidebar.cardRows"
    }

    /// The readouts a row shows.
    var rowFields: Set<SessionRowField> { didSet { persist(rowFields.map(\.rawValue), Key.rowFields) } }

    /// The status buckets the list keeps.
    var statusBuckets: Set<SessionStatusBucket> { didSet { persist(statusBuckets.map(\.rawValue), Key.statusBuckets) } }

    /// The pull-request buckets the list keeps.
    var prBuckets: Set<SessionPullRequestBucket> { didSet { persist(prBuckets.map(\.rawValue), Key.prBuckets) } }

    /// The projects the list keeps.
    var projectFilter: Set<String> { didSet { persist(Array(projectFilter), Key.projectFilter) } }

    /// The profiles the list keeps.
    var profileFilter: Set<String> { didSet { persist(Array(profileFilter), Key.profileFilter) } }

    /// Whether a project lane shows every conversation or only the recent ones.
    var showAllSessions: Bool { didSet { defaults.set(showAllSessions, forKey: Key.showAllSessions) } }

    /// Whether the list shows the archived conversations.
    var showArchived: Bool { didSet { defaults.set(showArchived, forKey: Key.showArchived) } }

    /// Whether the rows are the desktop's inbox-style cards.
    ///
    /// The desktop's sidebar has two row shapes: the one-line row (the
    /// shipped default) and the inbox-style card, which carries the last
    /// message under the title
    /// (apps/desktop/src/app/chat/sidebar/session-row.tsx:84-87). The switch
    /// lives in the filter menu ("收件匣樣式",
    /// apps/desktop/src/app/chat/sidebar/filter-menu.tsx:317-319) and the
    /// desktop ships it OFF (store/layout.ts:346).
    ///
    /// The card is the only shape with room for the preview, so the desktop
    /// does not even offer the preview field while the rows are one-line
    /// (filter-menu.tsx:221-232).
    var cardRows: Bool { didSet { defaults.set(cardRows, forKey: Key.cardRows) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // A stored empty list is a choice (every box unchecked), so only a
        // missing key falls back to the shipped view.
        if let stored = defaults.stringArray(forKey: Key.rowFields) {
            rowFields = Set(stored.compactMap(SessionRowField.init(rawValue:)))
        } else {
            rowFields = SessionFilterStore.defaultRowFields
        }
        if let stored = defaults.stringArray(forKey: Key.statusBuckets) {
            statusBuckets = Set(stored.compactMap(SessionStatusBucket.init(rawValue:)))
        } else {
            statusBuckets = Set(SessionStatusBucket.selectable)
        }
        if let stored = defaults.stringArray(forKey: Key.prBuckets) {
            prBuckets = Set(stored.compactMap(SessionPullRequestBucket.init(rawValue:)))
        } else {
            prBuckets = Set(SessionPullRequestBucket.allCases)
        }
        projectFilter = Set(defaults.stringArray(forKey: Key.projectFilter) ?? [])
        profileFilter = Set(defaults.stringArray(forKey: Key.profileFilter) ?? [])
        showAllSessions = defaults.object(forKey: Key.showAllSessions) as? Bool ?? true
        showArchived = defaults.object(forKey: Key.showArchived) as? Bool ?? false
        cardRows = defaults.object(forKey: Key.cardRows) as? Bool ?? false
    }

    // MARK: Narrowing

    /// Whether the preferences narrow the list.
    ///
    /// The desktop's filters are off when their list is empty
    /// (`$sidebarFiltersActive`); a phone ships with every bucket checked,
    /// so "narrowing" means "not every bucket is checked".
    var filtersActive: Bool {
        narrowsList || showArchived
    }

    /// Whether the preferences hide conversations.
    ///
    /// The archived scope is a view of its own set rather than a narrowing of
    /// this one, so it stays out of this count.
    var narrowsList: Bool {
        statusBuckets != Set(SessionStatusBucket.selectable)
            || prBuckets != Set(SessionPullRequestBucket.allCases)
            || !projectFilter.isEmpty
            || !profileFilter.isEmpty
    }

    /// Whether anything moved off the shipped view — what makes a reset worth
    /// offering (the desktop's `$sidebarViewCustomized`).
    var viewCustomized: Bool {
        rowFields != SessionFilterStore.defaultRowFields
            || !showAllSessions
            || cardRows
            || filtersActive
    }

    /// Every knob this store owns, back to the view as it ships.
    ///
    /// The desktop's reset also drops the grouping and the sort
    /// (`resetSidebarView`); the phone's live list does that itself.
    func resetToDefaults() {
        rowFields = SessionFilterStore.defaultRowFields
        statusBuckets = Set(SessionStatusBucket.selectable)
        prBuckets = Set(SessionPullRequestBucket.allCases)
        projectFilter = []
        profileFilter = []
        showAllSessions = true
        showArchived = false
        cardRows = false
    }

    // MARK: Keys

    /// The key a conversation's project files under.
    static func projectKey(for session: SessionInfo) -> String {
        session.projectKey ?? noProjectKey
    }

    /// The key a conversation's profile files under.
    static func profileKey(for session: SessionInfo) -> String {
        let name = (session.profile ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? defaultProfileKey : name
    }

    // MARK: Storage

    private func persist(_ values: [String], _ key: String) {
        defaults.set(values, forKey: key)
    }
}
