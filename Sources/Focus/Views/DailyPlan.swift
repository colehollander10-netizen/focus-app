#if canImport(AppKit)
import SwiftUI
import FocusCore

struct DailyPlan: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let morning = Calendar.current.component(.hour, from: model.now) < 12
        let task = model.yesterdayTask
        let timer = model.settings.timer
        let first = RoundTime.duration(model.customTime, at: model.now) ?? timer.focusDuration
        let count = model.settings.comfort.plannedRounds ?? timer.rounds
        let total = first + Double(count - 1) * timer.focusDuration
        VStack(spacing: 9) {
            Image(systemName: morning ? "sunrise.fill" : "scope")
                .font(.system(size: 23))
                .foregroundStyle(morning ? Theme.warning : Theme.focusGreen)
            Text(morning ? "Good morning" : "Ready when you are")
                .font(Theme.text(17, .semibold))
            Text("\(TimeText.short(total)) planned today · \(count) \(count == 1 ? "round" : "rounds")")
                .font(Theme.body)
                .foregroundStyle(.white.opacity(0.7))
            if let task {
                Text("Yesterday · \(task.title)")
                    .font(Theme.bodyMedium).lineLimit(2)
                    .multilineTextAlignment(.center).padding(.top, 8)
                CapsuleButton(title: "Continue task", systemName: "arrow.right", height: 28) {
                    model.pendingIntention = task.title
                    model.startPlannedRound()
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension AppModel {
    /// Compare mean recorded focus by two-hour start window, with observations
    /// on multiple days. Avoid inferring a pattern from one unusually long day.
    var rhythm: String? {
        let calendar = Calendar.current
        guard let cutoff = calendar.date(byAdding: .day, value: -28, to: now) else { return nil }
        let rounds = history.filter { $0.startedAt >= cutoff && $0.startedAt <= now && $0.focusSeconds >= 60 }
        guard let first = rounds.map(\.startedAt).min(), now.timeIntervalSince(first) >= 14 * 86400 else { return nil }
        let groups = Dictionary(grouping: rounds) { calendar.component(.hour, from: $0.startedAt) / 2 }
        let means = groups.compactMapValues { records -> Double? in
            guard Set(records.map { calendar.startOfDay(for: $0.startedAt) }).count >= 3 else { return nil }
            return records.reduce(0) { $0 + $1.focusSeconds } / Double(records.count)
        }
        guard means.count >= 2, let best = means.max(by: { $0.value < $1.value }),
              means.values.filter({ $0.rounded() == best.value.rounded() }).count == 1 else { return nil }
        func hour(_ value: Int) -> String {
            guard let time = calendar.date(bySettingHour: value % 24, minute: 0, second: 0, of: now) else { return "" }
            return time.formatted(.dateTime.hour())
        }
        return "Over the last 28 days, your longest rounds on average started between \(hour(best.key * 2)) and \(hour(best.key * 2 + 2)) (\(TimeText.short(best.value)) per round)."
    }
}
#endif
