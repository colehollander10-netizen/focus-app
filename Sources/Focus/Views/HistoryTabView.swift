#if canImport(AppKit)
import FocusCore
import SwiftUI

/// Past focus rounds grouped by day, newest first.
struct HistoryTabView: View {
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
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: []) {
                    ForEach(groups) { group in
                        HStack {
                            Text(dayTitle(group.day))
                                .font(Theme.rounded(12, .semibold))
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Text(TimeText.short(group.records.reduce(0) { $0 + $1.focusSeconds }))
                                .font(Theme.rounded(12, .medium).monospacedDigit())
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 6)
                        ForEach(group.records) { record in
                            HistoryRow(record: record)
                        }
                    }
                }
            }
        }
    }

    private func grouped(_ records: [RoundRecord]) -> [DayGroup] {
        let cal = Calendar.current
        let byDay = Dictionary(grouping: records.suffix(500)) { cal.startOfDay(for: $0.startedAt) }
        return byDay
            .map { DayGroup(day: $0.key, records: $0.value.sorted { $0.startedAt > $1.startedAt }) }
            .sorted { $0.day > $1.day }
    }

    private func dayTitle(_ day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    var record: RoundRecord

    var body: some View {
        let breakdown = FocusBreakdown.of(record.usage, using: model.settings.categorizer)
        HStack(spacing: 10) {
            Image(systemName: record.completed ? "checkmark.circle.fill" : "stop.circle")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(record.completed ? Theme.focusGreen : Theme.tertiaryText)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.taskTitle ?? "Round \(record.roundIndex)")
                    .font(Theme.rounded(13, .medium))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(1)
                Text("\(AppModel.clockFormatter.string(from: record.startedAt)) – \(AppModel.clockFormatter.string(from: record.endedAt))")
                    .font(Theme.rounded(11, .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
            }
            Spacer()
            HStack(spacing: -5) {
                ForEach(record.usage.prefix(3)) { entry in
                    UsageIcon(key: entry.key, name: entry.displayName, size: 18)
                }
            }
            if breakdown.total > 0 {
                Text("\(breakdown.percent)%")
                    .font(Theme.rounded(11, .bold).monospacedDigit())
                    .foregroundStyle(breakdown.percent >= 75 ? Theme.focusGreen : Theme.warning)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.fill))
            }
            Text(TimeText.short(record.focusSeconds))
                .font(Theme.rounded(12.5, .medium).monospacedDigit())
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 42)
        .hoverHighlight()
        .contextMenu {
            Button("Delete Round", role: .destructive) { model.deleteRecord(record.id) }
        }
    }
}
#endif
