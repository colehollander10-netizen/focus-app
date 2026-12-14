#if canImport(AppKit)
import FocusCore
import SwiftUI

/// Monday through Sunday in local time, including weeks with a daylight saving change.
private struct FocusWeek {
    let start: Date
    let nextSelection: Date?
    let sunday: Date
    let days: [DayStat]
    let records: [RoundRecord]
    let hasEarlier: Bool
    let isCurrent: Bool

    @MainActor init(model: AppModel, selection: Date?) {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        let date = min(selection ?? model.now, model.now)
        let monday = calendar.dateInterval(of: .weekOfYear, for: date)!.start
        let next = calendar.date(byAdding: .day, value: 7, to: monday)!
        start = monday
        let currentStart = calendar.dateInterval(of: .weekOfYear, for: model.now)!.start
        nextSelection = next < currentStart ? next : nil
        sunday = calendar.date(byAdding: .day, value: -1, to: next)!
        isCurrent = model.now < next
        hasEarlier = model.history.contains { $0.startedAt < monday }
        records = model.history.filter { $0.startedAt >= monday && $0.startedAt < next }
        var stats = StatsCalculator.lastDays(7, records: records, endingAt: sunday,
                                             categorizer: model.settings.categorizer, calendar: calendar)
        if isCurrent, let i = stats.firstIndex(where: { calendar.isDate($0.day, inSameDayAs: model.now) }) {
            stats[i].focusSeconds += model.inProgressFocusSeconds
        }
        days = stats.filter { $0.focusSeconds > 0 }
    }

    var title: String {
        if isCurrent { return "This week" }
        return (start..<sunday).formatted(.interval.month(.abbreviated).day().year())
    }
}

struct StatsTabView: View {
    @EnvironmentObject var model: AppModel
    private var selection = SwiftUICore.State<Date?>(wrappedValue: nil)

    var body: some View {
        let period = FocusWeek(model: model, selection: selection.wrappedValue)
        let week = period.days
        let total = week.reduce(0) { $0 + $1.focusSeconds }
        let today = period.isCurrent ? model.todaySummary : nil
        let apps = today?.topApps ?? Array(StatsCalculator.usage(of: period.records).sorted.prefix(5))
        let score = today?.breakdown ?? week.reduce(FocusBreakdown()) { $0 + $1.breakdown }
        let rounds = today?.rounds ?? week.reduce(0) { $0 + $1.rounds }
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 0) {
                    StatTile(title: period.isCurrent ? "Focus today" : "Week total", value: TimeText.short(today?.focusSeconds ?? total))
                    StatTile(title: "Rounds", value: "\(rounds)")
                    StatTile(title: "Score", value: score.total > 0 ? "\(score.percent)%" : "–")
                    if let today {
                        StatTile(title: "Streak", value: today.streakDays == 1 ? "1 day" : "\(today.streakDays) days")
                    } else {
                        StatTile(title: "Active days", value: "\(week.count)")
                    }
                }

                Rectangle().fill(Theme.hairline).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        CircleIconButton(systemName: "chevron.left", size: 24, help: "Previous week") {
                            selection.wrappedValue = Calendar.current.date(byAdding: .day, value: -7, to: period.start)
                        }
                        .disabled(!period.hasEarlier)
                        .opacity(period.hasEarlier ? 1 : 0.3)
                        CircleIconButton(systemName: "chevron.right", size: 24, help: "Next week") {
                            selection.wrappedValue = period.nextSelection
                        }
                        .disabled(period.isCurrent)
                        .opacity(period.isCurrent ? 0.3 : 1)
                        Text(period.title)
                            .font(Theme.sectionHeader)
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        if !period.isCurrent {
                            CapsuleButton(title: "This week", height: 24) { selection.wrappedValue = nil }
                        } else if !week.isEmpty {
                            Text("\(TimeText.short(total)) · \(week.count) day\(week.count == 1 ? "" : "s")")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    if week.isEmpty {
                        Text(period.isCurrent ? "Your focus time will appear here." : "No focus time recorded this week.")
                            .font(Theme.text(11))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: WeekBars.height)
                    } else {
                        WeekBars(days: week, now: model.now)
                    }
                }
                .padding(.horizontal, 2)

                if period.isCurrent, let rhythm = model.rhythm {
                    Label(rhythm, systemImage: "clock")
                        .font(Theme.body).foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.fill))
                }

                if !apps.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(period.isCurrent ? "Top today" : "Top apps that week")
                                .font(Theme.sectionHeader)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            if period.isCurrent { CopySummaryButton(height: 22) }
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                        let total = apps.reduce(0) { $0 + $1.seconds }
                        ForEach(apps.prefix(4)) { entry in
                            AppUsageRow(entry: entry, total: total, category: model.category(for: entry.key))
                        }
                    }
                }
            }
        }
    }
}

/// One bar per active day in the selected week, left to right from Monday. The slots are sized for a five-day
/// week, so Monday fills a fifth of the width and Friday all of it; weekend days add slots.
struct WeekBars: View {
    var days: [DayStat]
    var now: Date
    static let height: CGFloat = 104
    private static let spacing: CGFloat = 8

    var body: some View {
        let slots = max(5, days.count)
        let peak = max(days.map(\.focusSeconds).max() ?? 0, 3600)
        GeometryReader { geo in
            let width = (geo.size.width - Self.spacing * CGFloat(slots - 1)) / CGFloat(slots)
            HStack(alignment: .bottom, spacing: Self.spacing) {
                ForEach(days) { day in
                    let isToday = Calendar.current.isDate(day.day, inSameDayAs: now)
                    VStack(spacing: 4) {
                        Text(Self.hours(day.focusSeconds))
                            .font(Theme.caption)
                            .foregroundStyle(isToday ? Theme.primaryText : Theme.secondaryText)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(isToday ? Theme.focusGreen : Theme.focusGreen.opacity(0.55))
                            .frame(width: min(width, 24), height: max(4, (Self.height - 36) * CGFloat(day.focusSeconds / peak)))
                        Text(day.day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(Theme.caption)
                            .foregroundStyle(isToday ? Theme.primaryText : Theme.secondaryText)
                    }
                    .frame(width: width)
                    .help("\(day.day.formatted(.dateTime.weekday(.wide))): \(TimeText.short(day.focusSeconds)), \(day.rounds) round\(day.rounds == 1 ? "" : "s")")
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .frame(height: Self.height)
        .animation(Theme.spring, value: days.map(\.focusSeconds))
    }

    /// "2.5h" from an hour up, "45m" below.
    static func hours(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return TimeText.short(seconds) }
        guard seconds >= 3600 else { return "\(Int(seconds / 60))m" }
        let h = seconds / 3600
        return h.truncatingRemainder(dividingBy: 1) < 0.05 ? "\(Int(h))h" : String(format: "%.1fh", h)
    }
}

struct StatTile: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.text(15, .medium).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(Theme.text(10.5))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }
}
#endif
