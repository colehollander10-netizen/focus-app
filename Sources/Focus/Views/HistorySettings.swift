#if canImport(AppKit)
import FocusCore
import SwiftUI

/// Past focus rounds grouped by day, newest first.
struct HistorySettings: View {
    @EnvironmentObject var model: AppModel

    private struct DayGroup: Identifiable {
        var day: Date
        var records: [RoundRecord]
        var id: Date { day }
    }

    var body: some View {
        let groups = grouped(model.history)
        if groups.isEmpty {
            EmptyStateView(
                systemName: "clock.arrow.circlepath",
                title: "No history yet",
                message: "Finished focus rounds are saved here with the apps you used.")
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    HStack {
                        Text(dayTitle(group.day))
                            .font(Theme.sectionHeader)
                            .foregroundStyle(Theme.secondaryText)
                        Spacer()
                        Text(TimeText.short(group.records.reduce(0) { $0 + $1.focusSeconds }))
                            .font(Theme.caption)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                    ForEach(group.records) { record in
                        HistoryRow(record: record)
                    }
                }
            }
        }
    }

    private func grouped(_ records: [RoundRecord]) -> [DayGroup] {
        let cal = Calendar.current
        let byDay = Dictionary(grouping: records) { cal.startOfDay(for: $0.startedAt) }
        return byDay
            .map { DayGroup(day: $0.key, records: $0.value.sorted { $0.startedAt > $1.startedAt }) }
            .sorted { $0.day > $1.day }
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        if !cal.isDate(day, equalTo: model.now, toGranularity: .year) { return day.formatted(date: .abbreviated, time: .omitted) }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    var record: RoundRecord

    var body: some View {
        let breakdown = FocusBreakdown.of(record.usage, using: model.settings.categorizer)
        HStack(spacing: 8) {
            Circle()
                .fill(record.completed ? Theme.focusGreen : Theme.tertiaryText)
                .frame(width: 5, height: 5)
                .frame(width: 10)
                .help(record.completed ? "Completed" : "\(TimeText.short(record.focusSeconds)) focused")
            VStack(alignment: .leading, spacing: 0) {
                Text(record.taskTitle ?? "Round \(record.roundIndex)")
                    .font(Theme.body)
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text("\(AppModel.clockFormatter.string(from: record.startedAt)) – \(AppModel.clockFormatter.string(from: record.endedAt)) · \(TimeText.short(record.focusSeconds))")
                    .font(Theme.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 6)
            HStack(spacing: -4) {
                ForEach(record.usage.prefix(3)) { entry in
                    UsageIcon(key: entry.key, name: entry.displayName, size: 14)
                }
            }
            if breakdown.total > 0 {
                Text("\(breakdown.percent)%")
                    .font(Theme.caption)
                    .foregroundStyle(breakdown.percent >= 75 ? Theme.focusGreen : Theme.warning)
                    .frame(width: 32, alignment: .trailing)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .hoverHighlight()
        .contextMenu {
            Button("Delete Round", role: .destructive) { model.deleteRecord(record.id) }
        }
    }
}
#endif
