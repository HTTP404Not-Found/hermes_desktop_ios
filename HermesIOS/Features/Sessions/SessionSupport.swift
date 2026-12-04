import Foundation
import Observation
import SwiftUI
import UIKit

// MARK: - Row status

/// The one mark a session row carries.
///
/// The desktop resolves this from live runtime atoms (a running turn, a
/// pending approval). A phone only has what the gateway reports on the session
/// row itself, so the state is derived from the three things that row carries:
/// whether the agent is still working on it, whether it owes the user a look,
/// and how many times the phone has failed to act on it.
enum SessionStatus: String, CaseIterable, Identifiable {
    case idle
    case busy
    case error
    case attention

    var id: String { rawValue }

    var label: String {
        switch self {
        case .idle: return "閒置"
        case .busy: return "執行中"
        case .error: return "發生錯誤"
        case .attention: return "需要關注"
        }
    }

    var tint: Color {
        switch self {
        case .idle: return Palette.textQuaternary
        case .busy: return Primitive.blue
        case .error: return Palette.danger
        case .attention: return Palette.warning
        }
    }

    var isPulsing: Bool { self == .busy }

    init(session: SessionInfo, failureStreak: Int) {
        if failureStreak > 0 {
            self = .error
        } else if session.isActive == true {
            self = .busy
        } else if session.unread == true {
            self = .attention
        } else {
            self = .idle
        }
    }
}

// MARK: - Dates

/// The date dividers the desktop buckets its sidebar rows under.
enum SessionDateBucket: String, CaseIterable, Identifiable {
    case today
    case yesterday
    case thisWeek
    case earlier

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .thisWeek: return "本週"
        case .earlier: return "更早"
        }
    }
}

enum SessionClock {
    static func bucket(for date: Date?, now: Date = Date()) -> SessionDateBucket {
        guard let date else { return .earlier }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? 0
        switch days {
        case ...0: return .today
        case 1: return .yesterday
        case 2..<7: return .thisWeek
        default: return .earlier
        }
    }

    /// The desktop's "2h" / "Yesterday", in the phone's words.
    static func age(for date: Date?, now: Date = Date()) -> String {
        guard let date else { return "" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "剛剛" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分鐘" }
        switch bucket(for: date, now: now) {
        case .today: return "\(Int(seconds / 3600)) 小時"
        case .yesterday: return "昨天"
        case .thisWeek: return "\(Int(seconds / 86400)) 天"
        case .earlier: return dayLabel(date)
        }
    }

    static func dayLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }

    static func timeLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func stamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 1)月\(parts.day ?? 1)日 \(timeLabel(date))"
    }
}

// MARK: - Numbers

enum SessionFormat {
    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return String(count)
    }

    static func cost(_ usd: Double) -> String {
        guard usd > 0 else { return "$0.00" }
        if usd < 0.01 { return String(format: "$%.4f", usd) }
        return String(format: "$%.2f", usd)
    }
}

// MARK: - Filters

/// The sidebar filter menu, reduced to what a phone can show as chips.
enum SessionListFilter: String, CaseIterable, Identifiable {
    case all
    case unread
    case pinned
    case busy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .unread: return "未讀"
        case .pinned: return "已置頂"
        case .busy: return "執行中"
        }
    }

    func apply(_ items: [SessionListItem]) -> [SessionListItem] {
        switch self {
        case .all: return items
        case .unread: return items.filter(\.isUnread)
        case .pinned: return items.filter(\.isPinned)
        case .busy: return items.filter { $0.status == .busy }
        }
    }
}

// MARK: - Row model

/// One line of the session list, whether it came from the loaded session page
/// or from a search hit the page did not carry.
struct SessionListItem: Identifiable {
    let id: String
    let title: String
    let preview: String
    let model: String?
    let branch: String?
    let date: Date?
    let isPinned: Bool
    let isUnread: Bool
    let status: SessionStatus
    let session: SessionInfo

    init(session: SessionInfo, failureStreak: Int) {
        id = session.id
        title = session.displayTitle
        preview = (session.preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        model = session.model
        branch = session.gitBranch
        date = session.lastActive ?? session.startedAt
        isPinned = session.pinned == true
        isUnread = session.unread == true
        status = SessionStatus(session: session, failureStreak: failureStreak)
        self.session = session
    }
}

extension SessionListItem {
    /// A search hit that the loaded page does not carry still needs a row: the
    /// snippet the gateway returned stands in for the missing preview.
    init(result: SessionSearchResult, known: SessionInfo?, failureStreak: Int) {
        let info: SessionInfo
        if let known {
            info = known
        } else {
            info = SessionInfo(
                id: result.sessionID,
                title: result.title,
                preview: result.snippet,
                model: result.model,
                lastActive: result.lastActive,
                source: result.source
            )
        }
        self.init(session: info, failureStreak: failureStreak)
    }
}

/// A date divider and the rows under it.
struct SessionGroup: Identifiable {
    let bucket: SessionDateBucket
    let items: [SessionListItem]

    var id: String { bucket.rawValue }
}

// MARK: - Row view

/// The session row: a status dot, the title, the last message and the marks
/// that make a row scannable without reading it.
struct SessionRowView: View {
    let item: SessionListItem
    var accent: Color = Primitive.blue
    var showsCheck: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(color: item.status.tint, isPulsing: item.status.isPulsing)
                .padding(.top, 7)
                .accessibilityLabel(item.status.label)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)

                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.textTertiary)
                            .accessibilityLabel("已置頂")
                    }

                    if item.isUnread {
                        Circle()
                            .fill(accent)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("未讀")
                    }

                    Spacer(minLength: 4)

                    if showsCheck {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(accent)
                            .accessibilityLabel("目前開啟中")
                    }

                    Text(SessionClock.age(for: item.date))
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                }

                if !item.preview.isEmpty {
                    Text(item.preview)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if item.model != nil || (item.branch?.isEmpty == false) {
                    HStack(spacing: 6) {
                        if let model = item.model, !model.isEmpty {
                            Text(model)
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                        }
                        if let branch = item.branch, !branch.isEmpty {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.triangle.branch")
                                    .font(.system(size: 9))
                                Text(branch)
                                    .font(Typo.monoSmall)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Clipboard

enum SessionClipboard {
    @discardableResult
    static func copy(_ value: String) -> Bool {
        UIPasteboard.general.string = value
        return true
    }
}

// MARK: - Export payload

/// The JSON the desktop writes when a chat is exported, mirrored field for
/// field so a file exported from the phone opens the same way.
struct SessionExportPayload: Codable {
    var exportedAt: Date
    var sessionID: String
    var title: String?
    var session: SessionInfo
    var messageCount: Int
    var messages: [SessionMessage]
}

// MARK: - Share sheet

struct SessionShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Local store

/// The session screens' own state.
///
/// The shared store covers opening, pinning, archiving and deleting a
/// conversation. Renaming and exporting are not in it, and neither is the
/// failure streak the row's error dot reads — so those live here, next to a
/// client of our own that talks to the same gateway.
@MainActor
@Observable
final class SessionsStore {
    private(set) var isWorking = false
    private(set) var errorMessage: String?
    private(set) var failureStreaks: [String: Int] = [:]

    @ObservationIgnored private let client = HermesClient()

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    /// How many times in a row the phone has failed to act on this session.
    /// The gateway does not report a streak of its own, so the count is what
    /// the phone actually saw.
    func failureStreak(for session: SessionInfo) -> Int {
        let recorded = failureStreaks[session.id] ?? 0
        let handoffFailed = session.handoffState == "failed" || session.handoffState == "error"
        return handoffFailed ? max(recorded, 1) : recorded
    }

    /// Reads one conversation straight from the gateway — the detail screen
    /// needs it for a session the loaded list does not carry.
    func session(id: String) async throws -> SessionInfo {
        try await client.session(id: id)
    }

    @discardableResult
    func rename(_ session: SessionInfo, to title: String) async -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await client.mutateSession(id: session.id, body: ["title": .string(trimmed)])
            failureStreaks[session.id] = nil
            errorMessage = nil
            return true
        } catch {
            recordFailure(session.id, error)
            return false
        }
    }

    /// Writes the conversation to a temporary JSON file and hands back its URL.
    func export(_ session: SessionInfo) async -> URL? {
        isWorking = true
        defer { isWorking = false }
        do {
            let detail = try await client.session(id: session.id)
            let transcript = try await client.sessionMessages(
                id: session.id,
                limit: 500,
                offset: 0,
                order: "oldest"
            )
            let messages = transcript.messages ?? []
            let payload = SessionExportPayload(
                exportedAt: Date(),
                sessionID: session.id,
                title: detail.title,
                session: detail,
                messageCount: messages.count,
                messages: messages
            )
            let data = try HermesCoding.encoder.encode(payload)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(Self.exportFilename(for: session))
            try data.write(to: url, options: .atomic)
            failureStreaks[session.id] = nil
            errorMessage = nil
            return url
        } catch {
            recordFailure(session.id, error)
            return nil
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private func recordFailure(_ id: String, _ error: Error) {
        failureStreaks[id] = (failureStreaks[id] ?? 0) + 1
        errorMessage = HermesStore.describe(error)
    }

    private static func exportFilename(for session: SessionInfo) -> String {
        let slug = session.displayTitle
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "-" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let idPart = String(session.id.prefix(8))
        return "\(slug.isEmpty ? "session" : slug)-\(idPart).json"
    }
}
