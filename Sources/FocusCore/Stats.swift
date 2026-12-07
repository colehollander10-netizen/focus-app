import Foundation

/// Totals for one calendar day.
public struct DayStat: Identifiable, Equatable, Sendable {
    public var day: Date
    public var focusSeconds: TimeInterval
    public var rounds: Int
    public var breakdown: FocusBreakdown

    public var id: Date { day }
    public var focusMinutes: Double { focusSeconds / 60 }
}

public struct StatsSummary: Equatable, Sendable {
    public var focusSeconds: TimeInterval
    public var rounds: Int
    public var breakdown: FocusBreakdown
    public var topApps: [UsageEntry]
    /// Consecutive days (ending today, or yesterday if today has nothing yet) with at least one completed round.
    public var streakDays: Int
}

public enum StatsCalculator {
    /// Records whose start falls within the day containing `date`.
    public static func records(_ records: [RoundRecord], on date: Date, calendar: Calendar = .current) -> [RoundRecord] {
        records.filter { calendar.isDate($0.startedAt, inSameDayAs: date) }
    }

    public static func usage(of records: [RoundRecord]) -> UsageLedger {
        var ledger = UsageLedger()
        for r in records { ledger.merge(UsageLedger(entries: r.usage)) }
        return ledger
    }

    /// Summary for the day containing `now`. `extraUsage`/`extraFocus` let the caller include the
    /// in-progress round that hasn't been written to history yet.
    public static func summary(
        records: [RoundRecord], on now: Date, categorizer: Categorizer,
        extraUsage: UsageLedger = UsageLedger(), extraFocus: TimeInterval = 0,
        topCount: Int = 5, calendar: Calendar = .current
    ) -> StatsSummary {
        let today = Self.records(records, on: now, calendar: calendar)
        var ledger = usage(of: today)
        ledger.merge(extraUsage)
        let sorted = ledger.sorted
        return StatsSummary(
            focusSeconds: today.reduce(0) { $0 + $1.focusSeconds } + extraFocus,
            rounds: today.filter(\.completed).count,
            breakdown: FocusBreakdown.of(sorted, using: categorizer),
            topApps: Array(sorted.prefix(topCount)),
            streakDays: streak(records: records, endingAt: now, calendar: calendar)
        )
    }

    /// One entry per day for the `days` days ending with the day containing `now` (oldest first).
    public static func lastDays(
        _ days: Int, records: [RoundRecord], endingAt now: Date, categorizer: Categorizer,
        calendar: Calendar = .current
    ) -> [DayStat] {
        let todayStart = calendar.startOfDay(for: now)
        var byDay: [Date: [RoundRecord]] = [:]
        for r in records {
            byDay[calendar.startOfDay(for: r.startedAt), default: []].append(r)
        }
        return (0..<max(days, 0)).reversed().compactMap { offset -> DayStat? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            let rs = byDay[day] ?? []
            return DayStat(
                day: day,
                focusSeconds: rs.reduce(0) { $0 + $1.focusSeconds },
                rounds: rs.filter(\.completed).count,
                breakdown: FocusBreakdown.of(usage(of: rs).sorted, using: categorizer)
            )
        }
    }

    public static func streak(records: [RoundRecord], endingAt now: Date, calendar: Calendar = .current) -> Int {
        let days = Set(records.filter(\.completed).map { calendar.startOfDay(for: $0.startedAt) })
        var day = calendar.startOfDay(for: now)
        if !days.contains(day) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: day), days.contains(yesterday) else { return 0 }
            day = yesterday
        }
        var count = 0
        while days.contains(day) {
            count += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return count
    }
}
