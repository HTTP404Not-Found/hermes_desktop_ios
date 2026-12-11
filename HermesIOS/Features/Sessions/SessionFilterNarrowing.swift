import Foundation

/// The narrowing the filter preferences apply to a list of conversations.
///
/// The desktop narrows the list before it groups it
/// (apps/desktop/src/app/chat/sidebar/index.tsx:521-586), so the flat list
/// is narrowed first and the grouping sees what is left. Both list surfaces
/// (the conversation list and the chat drawer) narrow the same way, the way
/// the desktop's one sidebar does.
@MainActor
struct SessionFilterNarrowing {
    /// The preferences the reader set.
    let filters: SessionFilterStore
    /// Which pull-request bucket a conversation falls in.
    let pullRequests: SessionPullRequestBucketStore
    /// The conversation that is open right now.
    let currentSessionID: String?
    /// Whether the profile boxes narrow anything: a list scoped to one
    /// profile is already that profile's, so the boxes only matter when the
    /// list covers every profile.
    let narrowsByProfile: Bool

    /// The conversations the preferences keep.
    ///
    /// Every group is a union: a conversation survives when its bucket is one
    /// of the checked ones, so checking nothing leaves nothing.
    func apply(_ items: [SessionListItem]) -> [SessionListItem] {
        items.filter(matches)
    }

    /// Whether one conversation survives the narrowing.
    func matches(_ item: SessionListItem) -> Bool {
        let bucket = SessionStatusBucket.bucket(for: item, currentSessionID: currentSessionID)
        guard filters.statusBuckets.contains(bucket) else { return false }

        if !filters.projectFilter.isEmpty {
            guard filters.projectFilter.contains(SessionFilterStore.projectKey(for: item.session)) else {
                return false
            }
        }

        if narrowsByProfile, !filters.profileFilter.isEmpty {
            guard filters.profileFilter.contains(SessionFilterStore.profileKey(for: item.session)) else {
                return false
            }
        }

        guard filters.prBuckets.contains(pullRequests.bucket(for: item.session)) else { return false }
        return true
    }
}
