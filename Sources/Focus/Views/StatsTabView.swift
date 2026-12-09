#if canImport(AppKit)
import Charts
import FocusCore
import SwiftUI

/// Today's totals, this week's working days, and today's top apps.
struct StatsTabView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let summary = model.todaySummary
        let week = model.thisWeek
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 0) {
                    StatTile(title: "Focus today", value: TimeText.short(summary.focusSeconds))
                    StatTile(title: "Rounds", value: "\(summary.rounds)")
                    StatTile(title: "Score", value: summary.breakdown.total > 0 ? "\(summary.breakdown.percent)%" : "–")
                    StatTile(title: "Streak", value: summary.streakDays == 1 ? "1 day" : "\(summary.streakDays) days")
                }

                Rectangle().fill(Theme.hairline).frame(height: 0.5)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("This week")
                            .font(Theme.sectionHeader)
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        if !week.isEmpty {
                            let total = week.reduce(0) { $0 + $1.focusSeconds }
                            Text("\(TimeText.short(total)) · \(week.count) day\(week.count == 1 ? "" : "s")")
                                .font(Theme.caption)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    if week.isEmpty {
                        Text("Finish a round and this week starts filling in.")
                            .font(Theme.text(11))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(maxWidth: .infinity, minHeight: WeekBars.height)
                    } else {
                        WeekBars(days: week, now: model.now)
                    }
                }
                .padding(.horizontal, 2)

                if !summary.topApps.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Top today")
                                .font(Theme.sectionHeader)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            CopySummaryButton(height: 22)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                        let total = summary.topApps.reduce(0) { $0 + $1.seconds }
                        ForEach(summary.topApps.prefix(4)) { entry in
                            AppUsageRow(entry: entry, total: total, category: model.category(for: entry.key))
                        }
                    }
                }
            }
        }
    }
}

/// One bar per working day this week, left to right from Monday. The slots are sized for a five-day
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
                            .fill(isToday ? Theme.tomato : Color.white.opacity(0.22))
                            .frame(width: min(width, 24), height: max(4, (Self.height - 36) * CGFloat(day.focusSeconds / peak)))
                        Text(day.day.formatted(.dateTime.weekday(.abbreviated)))
                            .font(Theme.caption)
                            .foregroundStyle(isToday ? Theme.secondaryText : Theme.tertiaryText)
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
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }
}
#endif
