#if canImport(AppKit)
import Charts
import FocusCore
import SwiftUI

/// Today's totals, a focus chart (today's rounds, or the last 7 days once there are two days of data), and today's top apps.
struct StatsTabView: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _selectedDay = SwiftUICore.State<Date?>(wrappedValue: nil)
    private var selectedDay: Date? { get { _selectedDay.wrappedValue } nonmutating set { _selectedDay.wrappedValue = newValue } }

    var body: some View {
        let summary = model.todaySummary
        let days = model.lastSevenDays
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    StatTile(title: "Focus today", value: TimeText.short(summary.focusSeconds))
                    StatTile(title: "Rounds", value: "\(summary.rounds)")
                    StatTile(title: "Focused", value: "\(summary.breakdown.percent)%")
                    StatTile(title: "Streak", value: summary.streakDays == 1 ? "1 day" : "\(summary.streakDays) days")
                }

                VStack(alignment: .leading, spacing: 8) {
                    // A week of mostly empty bars says nothing. Until there are two days to compare, chart today's rounds.
                    let showWeek = days.filter { $0.focusSeconds > 0 }.count >= 2
                    let rounds = StatsCalculator.records(model.history, on: model.now)
                    HStack {
                        Text(showWeek ? "Last 7 days" : "Today")
                            .font(Theme.text(12, .semibold))
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Text(showWeek ? selectionLabel(days) : todayLabel(rounds))
                            .font(Theme.text(12, .medium).monospacedDigit())
                            .foregroundStyle(Theme.primaryText.opacity(0.8))
                    }
                    if showWeek {
                        WeekChart(days: days, selectedDay: _selectedDay.binding)
                            .frame(height: 120)
                    } else if rounds.isEmpty {
                        Text("Finish a round and it shows up here.")
                            .font(Theme.text(12))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        TodayChart(records: rounds)
                            .frame(height: 120)
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.fill))

                if !summary.topApps.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Top today")
                            .font(Theme.text(12, .semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 4)
                        let total = summary.topApps.reduce(0) { $0 + $1.seconds }
                        ForEach(summary.topApps.prefix(4)) { entry in
                            AppUsageRow(entry: entry, total: total, category: model.category(for: entry.key))
                        }
                    }
                }
            }
        }
    }

    private func todayLabel(_ records: [RoundRecord]) -> String {
        let total = records.reduce(0) { $0 + $1.focusSeconds }
        return records.isEmpty ? "" : "\(TimeText.short(total)) · \(records.count) round\(records.count == 1 ? "" : "s")"
    }

    private func selectionLabel(_ days: [DayStat]) -> String {
        let total = days.reduce(0) { $0 + $1.focusSeconds }
        guard let selectedDay, let day = days.first(where: { Calendar.current.isDate($0.day, inSameDayAs: selectedDay) }) else {
            return "\(TimeText.short(total)) total"
        }
        let name = day.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "\(name) · \(TimeText.short(day.focusSeconds)) · \(day.rounds) round\(day.rounds == 1 ? "" : "s")"
    }
}

struct WeekChart: View {
    var days: [DayStat]
    @Binding var selectedDay: Date?

    var body: some View {
        Chart(days) { day in
            BarMark(
                x: .value("Day", day.day, unit: .day),
                y: .value("Minutes", day.focusMinutes),
                width: .ratio(0.5)
            )
            .cornerRadius(4)
            .foregroundStyle(barColor(for: day))
        }
        .chartXSelection(value: $selectedDay)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { value in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel {
                    if let minutes = value.as(Double.self) {
                        Text(minutes >= 60 ? "\(Int(minutes / 60))h" : "\(Int(minutes))m")
                    }
                }
                .foregroundStyle(Theme.tertiaryText)
            }
        }
        .chartYScale(domain: 0...max(30, (days.map(\.focusMinutes).max() ?? 0) * 1.15))
    }

    private func barColor(for day: DayStat) -> Color {
        let isToday = Calendar.current.isDateInToday(day.day)
        if let selectedDay {
            return Calendar.current.isDate(day.day, inSameDayAs: selectedDay) ? Theme.tomato : Theme.tomato.opacity(0.35)
        }
        return isToday ? Theme.tomato : Theme.tomato.opacity(0.55)
    }
}

/// One bar per round today, labeled with its start time. Rounds you stopped early are dimmer.
struct TodayChart: View {
    var records: [RoundRecord]

    var body: some View {
        let sorted = records.sorted { $0.startedAt < $1.startedAt }
        Chart(Array(sorted.enumerated()), id: \.element.id) { index, record in
            BarMark(
                x: .value("Round", index),
                y: .value("Minutes", record.focusSeconds / 60),
                width: .fixed(18)
            )
            .cornerRadius(4)
            .foregroundStyle(record.completed ? Theme.tomato : Theme.tomato.opacity(0.4))
        }
        .chartXScale(domain: -0.6...(Double(max(sorted.count, 6)) - 0.4))
        .chartXAxis {
            AxisMarks(values: Array(sorted.indices)) { value in
                AxisValueLabel(centered: false) {
                    if let i = value.as(Int.self), sorted.indices.contains(i) {
                        Text(sorted[i].startedAt, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                    }
                }
                .foregroundStyle(Theme.tertiaryText)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.white.opacity(0.08))
                AxisValueLabel {
                    if let minutes = value.as(Double.self) { Text("\(Int(minutes))m") }
                }
                .foregroundStyle(Theme.tertiaryText)
            }
        }
        .chartYScale(domain: 0...max(30, (sorted.map { $0.focusSeconds / 60 }.max() ?? 0) * 1.15))
    }
}

struct StatTile: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(Theme.text(17, .bold).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(Theme.text(11, .medium))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.fill))
    }
}
#endif
