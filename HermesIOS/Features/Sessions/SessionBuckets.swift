import Foundation

// MARK: - Calendar buckets

/// The desktop's calendar bucketing, ported rule for rule.
///
/// The desktop's `calendarBucket()` (in `lib/time.ts`) is deliberately not a
/// rolling window: the human day ends at 4 AM, the week is the natural
/// calendar week, and the ranges coarsen with age. Everything below mirrors
/// that, so the phone divides the same conversations the same way.
///
/// This file is plain Foundation on purpose — the bucketing can be exercised
/// on its own, without the app's UI around it. The kinds it hands back
/// (`SessionDateBucket`) live next door in SessionSupport.swift.
enum SessionBuckets {

    /// The human day does not end at midnight — it ends when you sleep, so the
    /// boundary sits at 4 AM. A 1 AM session belongs to the previous evening.
    static let dayRolloverHour = 4

    /// A Gregorian calendar in the device's time zone.
    ///
    /// The desktop's `Date` arithmetic is always Gregorian, whatever calendar
    /// the locale prefers, so the port keeps that.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// The locale's first day of the week, in the JavaScript `getDay()`
    /// convention the desktop speaks (0 = Sunday … 6 = Saturday).
    ///
    /// `Calendar.firstWeekday` uses 1 = Sunday … 7 = Saturday, so the two
    /// conventions differ by one.
    static func localeWeekStartDay(_ calendar: Calendar = .current) -> Int {
        calendar.firstWeekday - 1
    }

    /// The start of the nominal day a timestamp belongs to, honouring the
    /// 4 AM rollover: Saturday 1 AM belongs to Friday.
    static func nominalDayStart(_ date: Date, calendar: Calendar = SessionBuckets.calendar) -> Date {
        calendar.startOfDay(for: date.addingTimeInterval(-Double(dayRolloverHour) * 3600))
    }

    /// The start of the calendar week containing a date, walking back to the
    /// locale's first day of the week.
    static func startOfLocalWeek(
        _ date: Date,
        weekStartsOn: Int,
        calendar: Calendar = SessionBuckets.calendar
    ) -> Date {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day) - 1
        let back = (weekday - weekStartsOn + 7) % 7
        return calendar.date(byAdding: .day, value: -back, to: day) ?? day
    }

    /// One dated group, as the desktop's `calendarBucket()` describes it:
    /// the kind of range it covers, the key that identifies it and the
    /// nominal day start the month labels are formatted out of.
    struct Bucket {
        /// The kind's raw value, matching `SessionDateBucket.rawValue`.
        let kind: String
        let key: String
        let at: Date
    }

    /// The desktop's `calendarBucket()`.
    ///
    /// The ranges are coarse, non-overlapping calendar ranges — one divider
    /// per range of activity, never one per day.
    static func bucket(
        for date: Date,
        now: Date = Date(),
        weekStartsOn: Int? = nil,
        calendar: Calendar = SessionBuckets.calendar
    ) -> Bucket {
        let weekStart = weekStartsOn ?? localeWeekStartDay()
        let nominal = nominalDayStart(date, calendar: calendar)
        let todayNominal = nominalDayStart(now, calendar: calendar)
        // The number of day boundaries between the two nominal days, oldest
        // first, so a past date counts positive.
        let dayDiff = calendar.dateComponents([.day], from: nominal, to: todayNominal).day ?? 0

        if dayDiff <= 0 {
            return Bucket(kind: "today", key: "today", at: nominal)
        }

        if dayDiff == 1 {
            return Bucket(kind: "yesterday", key: "yesterday", at: nominal)
        }

        let weekStartDate = startOfLocalWeek(todayNominal, weekStartsOn: weekStart, calendar: calendar)

        if nominal >= weekStartDate {
            return Bucket(kind: "thisWeek", key: "this-week", at: nominal)
        }

        if let lastWeekStart = calendar.date(byAdding: .day, value: -7, to: weekStartDate), nominal >= lastWeekStart {
            return Bucket(kind: "lastWeek", key: "last-week", at: nominal)
        }

        let sameYear = calendar.component(.year, from: nominal) == calendar.component(.year, from: todayNominal)

        if sameYear, calendar.component(.month, from: nominal) == calendar.component(.month, from: todayNominal) {
            return Bucket(kind: "thisMonth", key: "this-month", at: nominal)
        }

        // `YYYY-M` with a zero-based month, the desktop's key format.
        let ym = monthKey(for: nominal, calendar: calendar)

        return sameYear
            ? Bucket(kind: "month", key: "m-\(ym)", at: nominal)
            : Bucket(kind: "monthYear", key: "my-\(ym)", at: nominal)
    }

    /// The desktop's month key: `YYYY-M`, the month zero-based (JavaScript's
    /// `getMonth()`).
    static func monthKey(for date: Date, calendar: Calendar = SessionBuckets.calendar) -> String {
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date) - 1
        return "\(year)-\(month)"
    }


    // MARK: - Head run

    /// How many conversations the newest, untitled run aims to hold.
    ///
    /// The desktop's `TARGET_HEAD_SESSIONS`
    /// (apps/desktop/src/lib/session-date-groups.ts:23).
    static let targetHeadSessions = 5

    /// The smallest gap that counts as a break in the activity.
    ///
    /// The desktop's `MIN_RUN_BREAK_MS` (:24): thirty minutes. A shorter
    /// pause is not one — it would slice a burst of quick conversations.
    static let minRunBreak: TimeInterval = 30 * 60

    /// The gap that always ends the run.
    ///
    /// The desktop's `MAX_RUN_GAP_MS` (:25): eight hours. Without it a
    /// sparse list would chain weeks of old conversations into one giant
    /// untitled head.
    static let maxRunGap: TimeInterval = 8 * 3600

    /// The oldest timestamp still inside the untitled head.
    ///
    /// The desktop leaves the newest handful of conversations without a title
    /// (`headRunCutoffMs`, :44). The cut is made at a real pause in the
    /// activity, and the head is sized to land close to five conversations.
    ///
    /// Returns `-.infinity` when every conversation is one run, and
    /// `+.infinity` when there is no head at all.
    static func headRunCutoff(
        times: [Date],
        now: Date = Date(),
        weekStartsOn: Int? = nil,
        calendar: Calendar = SessionBuckets.calendar
    ) -> Date {
        let sorted = times.sorted(by: >)
        guard sorted.count > 1 else { return .distantPast }

        var bestIndex = -1
        var bestScore = Double.infinity
        var runEnded = false

        for index in 1..<sorted.count {
            let gap = sorted[index - 1].timeIntervalSince(sorted[index])
            let endsRun = gap > maxRunGap

            if gap >= minRunBreak || endsRun {
                // The head size closest to the target, on a log scale.
                let score = abs(log(Double(index) / Double(targetHeadSessions)))
                if score < bestScore {
                    bestScore = score
                    bestIndex = index
                    runEnded = endsRun
                }
            }

            if endsRun { break }
        }

        guard bestIndex > 0 else { return .distantPast }

        if runEnded {
            // The head would carry the same title as the group under it, so
            // it is dissolved: a divider never strands near-identical
            // neighbours (the desktop's fuzzy-merge rule, :74-83).
            let headBucket = bucket(for: sorted[0], now: now, weekStartsOn: weekStartsOn, calendar: calendar)
            let belowBucket = bucket(for: sorted[bestIndex], now: now, weekStartsOn: weekStartsOn, calendar: calendar)
            if headBucket.key == belowBucket.key {
                return .distantFuture
            }
        }

        return sorted[bestIndex - 1]
    }

    // MARK: - Labels

    /// "11月" — the desktop's `fmtMonth`.
    static func monthLabel(at date: Date) -> String {
        monthFormatter.string(from: date)
    }

    /// "2025年11月" — the desktop's `fmtMonthYear`.
    static func monthYearLabel(at date: Date) -> String {
        monthYearFormatter.string(from: date)
    }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.setLocalizedDateFormatFromTemplate("MMMM")
        return formatter
    }()

    private static let monthYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return formatter
    }()

    // MARK: - Age

    /// The desktop's `formatAgo()`: the coarsest sensible unit, so an old
    /// conversation reads "400 天" rather than "9600 小時".
    static func formatAgo(from date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "剛剛" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分鐘" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小時" }
        return "\(Int(seconds / 86400)) 天"
    }
}
