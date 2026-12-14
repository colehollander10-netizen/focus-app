#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Hosts the callout that drops from the menu bar when you've been on a distracting app or site too long.
struct NudgeRootView: View {
    @EnvironmentObject var model: AppModel
    var onSizeChange: @MainActor (CGSize) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            if model.nudgeStage >= .callout, let activity = model.currentActivity {
                NudgeView(activity: activity)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let recap = model.recap {
                RecapView(recap: recap)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let wrap = model.dayWrap {
                DayWrapView(wrap: wrap)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let reminder = model.reminder {
                ReminderCard(reminder: reminder)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Theme.shadowInset)
        .padding(.top, 6)
        .padding(.bottom, Theme.shadowInset + 8)
        .frame(width: Theme.panelWidth + Theme.shadowInset * 2, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { onSizeChange(geo.size) }
                    .onChange(of: geo.size) { _, newSize in onSizeChange(newSize) }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(Theme.spring, value: model.nudgeStage >= .callout)
        .animation(Theme.spring, value: model.recap)
        .animation(Theme.spring, value: model.dayWrap)
        .animation(Theme.quickSpring, value: model.reminder)
    }
}

/// End-of-day card: what today added up to. Stays until dismissed.
struct DayWrapView: View {
    @EnvironmentObject var model: AppModel
    var wrap: DayWrap

    private static let indigo = Color(red: 0.55, green: 0.52, blue: 1.0)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(Self.indigo.opacity(0.2))
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Self.indigo)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(wrap.focusSeconds > 0 ? "That's a wrap." : "Nothing logged today.")
                        .font(Theme.title)
                        .foregroundStyle(Theme.primaryText)
                    Text(subtitle)
                        .font(Theme.text(11.5))
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer(minLength: 0)
            }

            if wrap.focusSeconds > 0 {
                HStack(spacing: 8) {
                    stat(TimeText.short(wrap.focusSeconds), "focused")
                    if wrap.rounds > 0 { stat("\(wrap.rounds)", wrap.rounds == 1 ? "round" : "rounds") }
                    if let percent = wrap.percent { stat("\(percent)%", "on task") }
                    if wrap.tasksDone > 0 { stat("\(wrap.tasksDone)", wrap.tasksDone == 1 ? "task done" : "tasks done") }
                }
            }

            if let longest = StatsCalculator.records(model.history, on: model.now).max(by: { $0.focusSeconds < $1.focusSeconds }) {
                Text("Your longest round was \(TimeText.short(longest.focusSeconds)), starting at \(AppModel.clockFormatter.string(from: longest.startedAt)).")
                    .font(Theme.body)
                    .foregroundStyle(Theme.primaryText.opacity(0.8))
            }
            HStack(spacing: 8) {
                CapsuleButton(title: "Done", prominent: true, height: 28) { model.dismissDayWrap() }
                if wrap.focusSeconds > 0 {
                    CopySummaryButton()
                    CapsuleButton(title: "Stats", height: 28) {
                        model.dismissDayWrap()
                        model.selectedTab = .stats
                        model.setExpanded(true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(Theme.panelPadding)
        .frame(width: Theme.panelWidth)
        .glassSurface(cornerRadius: 18, tint: Self.indigo.opacity(0.12), border: Self.indigo.opacity(0.35))
    }

    private var subtitle: String {
        if wrap.focusSeconds == 0 { return "Your timer is reset for tomorrow." }
        if let top = wrap.topAppName { return "Mostly in \(top). Your timer is reset for tomorrow." }
        return "Your timer is reset for tomorrow."
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(Theme.text(15, .medium).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

struct NudgeView: View {
    @EnvironmentObject var model: AppModel
    var activity: CurrentActivity

    var body: some View {
        let angry = model.nudgeStage == .angry
        let copy = NudgeCopy(
            name: activity.name, round: model.engine.round, task: model.currentTask?.title,
            streak: model.distractedStreak, roundTotal: model.roundSeconds(on: activity.key),
            variant: model.nudgeVariant)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                UsageIcon(key: activity.key, name: activity.name, size: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(angry ? copy.angryHeadline : copy.headline)
                        .font(Theme.title)
                        .foregroundStyle(Theme.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(angry ? copy.angryDetail : copy.detail)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                CapsuleButton(title: model.backToWorkTitle, systemName: "arrow.uturn.backward", prominent: true, height: 28) {
                    model.backToWork()
                }
                if activity.key.domain != nil, model.backToWorkClosesTab == false {
                    CapsuleButton(title: "Close tab", systemName: "xmark", height: 28) {
                        model.closeDistraction()
                    }
                }
                Spacer(minLength: 0)
                Button("5 more min") { model.snoozeDistraction() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .help("Stop nagging about \(activity.name) for 5 minutes. The time still counts as distracted.")
            }
        }
        .padding(Theme.panelPadding)
        .frame(width: Theme.panelWidth)
        .glassSurface(
            cornerRadius: 18,
            tint: angry ? Theme.glassAngry : Theme.glassWarn,
            border: Theme.warning.opacity(angry ? 0.8 : 0.45))
        .modifier(ShakeEffect(shakes: CGFloat(model.angerPulse)))
        .animation(.easeInOut(duration: 0.5), value: model.angerPulse)
        .animation(Theme.quickSpring, value: angry)
    }
}

/// "Round 2 done" card with how it went and the obvious next step.
struct RecapView: View {
    @EnvironmentObject var model: AppModel
    var recap: RoundRecap
    private var _arrived = SwiftUICore.State(wrappedValue: false)

    var body: some View {
        let engine = model.engine
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle().fill(Theme.focusGreen.opacity(0.18))
                    Image(systemName: recap.setComplete ? "trophy.fill" : "checkmark")
                        .font(Theme.title)
                        .foregroundStyle(Theme.focusGreen)
                        .symbolEffect(.bounce, value: _arrived.wrappedValue)
                        .onAppear { if recap.setComplete { _arrived.wrappedValue = true } }
                        .transition(.scale.combined(with: .opacity))
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(recap.setComplete ? "Set complete. That's \(model.rounds) rounds." : "Round \(recap.round) done.")
                        .font(Theme.title)
                        .foregroundStyle(Theme.primaryText)
                    Text(detail)
                        .font(Theme.caption)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { model.dismissRecap() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let title = recap.taskTitle {
                taskQuestion(title)
            }
            HStack(spacing: 6) {
                if engine.phase.isBreak && engine.isIdle {
                    CapsuleButton(title: "Start break", prominent: true, height: 28) {
                        model.startOrResume(); model.dismissRecap()
                    }
                } else {
                    CapsuleButton(title: "Close", prominent: true, height: 28) { model.dismissRecap() }
                }
                if model.recovery?.natural == true {
                    CapsuleButton(title: "+5 min focus", height: 28) { model.restoreRound() }
                        .help("Continue this round for five more minutes (⌘R)")
                }
                if engine.phase.isBreak {
                    CapsuleButton(title: "Skip break", height: 28) {
                        guard model.phase.isBreak else { return }
                        let wasIdle = model.engine.isIdle
                        model.skipBreak()
                        if wasIdle { model.startOrResume() }
                        model.dismissRecap()
                    }
                }
            }
        }
        .padding(Theme.panelPadding)
        .frame(width: Theme.panelWidth)
        .glassSurface(cornerRadius: 18, tint: Theme.glassGood, border: Theme.focusGreen.opacity(0.35))
    }

    /// "Finish ‘X’?" Done marks it complete (the next open task becomes current); Keep going keeps it for the next round.
    private func taskQuestion(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.focusGreen)
                Text("Finish “\(title)”?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                CapsuleButton(title: "Done", systemName: "checkmark", height: 28) { model.finishRecapTask() }
                CapsuleButton(title: "Keep going", systemName: "arrow.forward", height: 28) { model.keepRecapTask() }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    private var detail: String {
        var parts = [TimeText.short(recap.focusSeconds)]
        if let percent = recap.percent { parts.append("\(percent)% focused") }
        if let top = recap.topAppName { parts.append("mostly \(top)") }
        switch recap.callouts {
        case 0: parts.append("no nudges")
        case 1: parts.append("1 nudge")
        default: parts.append("\(recap.callouts) nudges")
        }
        return parts.joined(separator: " · ")
    }
}

/// The callout's lines. Picks one phrasing per distraction so the text doesn't flicker while it counts.
struct NudgeCopy {
    var name: String
    var round: Int
    var task: String?
    var streak: TimeInterval
    var roundTotal: TimeInterval
    var variant: Int

    private func pick(_ options: [String]) -> String { options[abs(variant) % options.count] }

    var headline: String {
        pick([
            "Hey. That's \(name).",
            "\(name)? In round \(round)?",
            "Caught you on \(name).",
            "This isn't the plan.",
        ])
    }

    var detail: String {
        if let task { return "You said you'd work on “\(task)”." }
        return "\(TimeText.short(streak)) on \(name). Round \(round) is still running."
    }

    var angryHeadline: String {
        pick([
            "Still on \(name). Really?",
            "Close \(name). Now.",
            "I'm not mad. I'm disappointed.",
            "\(name) is not your job.",
        ])
    }

    var angryDetail: String {
        "\(TimeText.short(roundTotal)) on \(name) this round. Every minute here comes out of your focus score."
    }
}
#endif
