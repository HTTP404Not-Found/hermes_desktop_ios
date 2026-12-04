import Foundation
import SwiftUI

// MARK: - Moments

/// The timestamps the automation screens show.
///
/// The gateway's clock and the phone's may sit in different zones, so every
/// moment is rendered in the phone's zone and named plainly; a job's own
/// schedule keeps the raw expression beside it.
enum AutoClock {

    /// "3 分鐘前" / "昨天" / "11月6日" for something that happened.
    static func age(for date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "剛剛" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分鐘前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小時前" }
        if seconds < 172800 { return "昨天" }
        if seconds < 604800 { return "\(Int(seconds / 86400)) 天前" }
        return dayLabel(date)
    }

    /// "2026年11月6日 09:00" for a moment that matters exactly.
    static func stamp(_ date: Date?) -> String {
        guard let date else { return "—" }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return "\(parts.year ?? 0)年\(parts.month ?? 1)月\(parts.day ?? 1)日 "
            + String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "11月6日 09:00" — the short form the run rows use.
    static func short(_ date: Date?) -> String {
        guard let date else { return "—" }
        let parts = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日 "
            + String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func dayLabel(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: date)
        return "\(parts.month ?? 1)月\(parts.day ?? 1)日"
    }
}

// MARK: - Numbers

enum AutoFormat {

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

    static func bytes(_ count: Int) -> String {
        let value = Double(count)
        if value >= 1_048_576 { return String(format: "%.1f MB", value / 1_048_576) }
        if value >= 1024 { return String(format: "%.1f KB", value / 1024) }
        return "\(count) B"
    }

    /// "1 分 30 秒" for a run's length.
    static func duration(seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) 分 \(seconds % 60) 秒" }
        return "\(minutes / 60) 小時 \(minutes % 60) 分"
    }
}

// MARK: - Intervals

/// The scheduler's own words for an interval job ("every 2h").
enum AutoInterval {
    static func phrase(minutes: Int) -> String {
        if minutes % 1440 == 0 { return "every \(minutes / 1440)d" }
        return minutes % 60 == 0 ? "every \(minutes / 60)h" : "every \(minutes)m"
    }
}

// MARK: - Routine grouping

/// The four shelves the desktop's routines panel keeps.
///
/// Problems come first: a routine that failed, one whose result never reached
/// its destination, and one whose slot sat in the past are the three a phone
/// should surface before anything else.
enum AutoRoutineGroup: String, CaseIterable, Identifiable {
    case attention
    case scheduled
    case paused
    case finished

    var id: String { rawValue }

    var title: String {
        switch self {
        case .attention: return "需要處理"
        case .scheduled: return "已排程"
        case .paused: return "已暫停"
        case .finished: return "已完成"
        }
    }
}

extension AutoRoutine {
    var group: AutoRoutineGroup {
        switch status {
        case .failed, .notDelivered, .overdue: return .attention
        case .paused: return .paused
        case .finished: return .finished
        case .running, .scheduled: return .scheduled
        }
    }

    /// Whether the scheduler still holds a further run for this routine.
    var isSpent: Bool {
        let text = (state ?? "").lowercased()
        if text == "completed" { return true }
        if text == "error", !["cron", "interval"].contains(scheduleKind ?? "") { return true }
        return false
    }

    /// The one-line reason the routine needs a look, when it has one.
    var issueLabel: String? {
        switch status {
        case .failed:
            return lastError ?? "最近一次執行失敗"
        case .notDelivered:
            return lastDeliveryError ?? "結果沒有送到目的地"
        case .overdue:
            return "排程時間已過，排程器可能沒有運作"
        default:
            return nil
        }
    }
}

// MARK: - Shared pieces

/// The "no data yet" / "could not load" placeholders the automation screens
/// share, so every one of them answers the same three states the same way.
struct AutoPlaceholder<Content: View>: View {
    var isLoading: Bool
    var isEmpty: Bool
    var errorMessage: String?
    var emptySystemImage: String
    var emptyTitle: String
    var emptyMessage: String
    var onRetry: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        if isLoading {
            ProgressView("正在載入…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            VStack(spacing: 14) {
                InlineBanner(kind: .error, title: "讀取失敗", message: errorMessage)
                if let onRetry {
                    SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise", action: onRetry)
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isEmpty {
            EmptyStateView(
                systemImage: emptySystemImage,
                title: emptyTitle,
                message: emptyMessage
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content
        }
    }
}

/// A row of facts, the way the desktop's detail panels lay them out.
struct AutoFactRow: View {
    var key: String
    var value: String
    var mono: Bool = false

    var body: some View {
        KeyValueRow(key: key, value: value, mono: mono)
    }
}
