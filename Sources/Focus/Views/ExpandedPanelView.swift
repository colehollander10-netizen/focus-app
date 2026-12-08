#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// The tall card that drops down from the pill.
struct ExpandedPanelView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            TaskSlot()
                .padding(.top, 12)
            timerRow.padding(.top, 8)
            HStack {
                Text(model.doneText)
                Spacer()
                Text(model.nextTransitionText)
            }
            .font(Theme.text(12.5, .medium).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
            .padding(.top, 2)

            SegmentedProgressBar(
                total: model.rounds,
                completed: model.engine.completedRounds,
                currentProgress: model.progress,
                inFocus: model.engine.phase == .focus && !model.engine.isIdle)
                .padding(.top, 10)

            PanelTabBar(selection: $model.selectedTab, taskCount: model.tasks.openCount)
                .padding(.top, 20)

            Group {
                switch model.selectedTab {
                case .session: SessionTabView()
                case .tasks: TasksTabView()
                case .stats: StatsTabView()
                case .history: HistoryTabView()
                }
            }
            .frame(height: 300, alignment: .top)
            .padding(.top, 14)
            .transition(.opacity)
            .id(model.selectedTab)
        }
        .padding(20)
        .frame(width: Theme.panelWidth)
        .glassSurface(cornerRadius: Theme.panelCorner)
        .animation(Theme.quickSpring, value: model.selectedTab)
    }

    private var header: some View {
        HStack {
            HStack(spacing: 6) {
                Text(model.headerTitle)
                    .font(Theme.text(13, .semibold))
                    .foregroundStyle(Theme.primaryText)
                    .contentTransition(.interpolate)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(Theme.fill))
            .overlay(Capsule().strokeBorder(Theme.hairline))
            .animation(Theme.quickSpring, value: model.headerTitle)

            Spacer()

            if model.canEndDay {
                EndDayButton { model.endDay() }
                    .transition(.opacity)
            }
            CircleIconButton(systemName: "gearshape.fill", size: 30, iconSize: 13, help: "Settings (⌘,)") {
                SettingsWindowController.shared.show()
            }
        }
    }

    private var timerRow: some View {
        let parts = TimeText.clockParts(model.remaining)
        let engine = model.engine
        return HStack(alignment: .center) {
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(parts.major)
                    .font(.system(size: 76, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                Text(parts.minor)
                    .font(.system(size: 36, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
            }
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy(duration: 0.3), value: TimeText.displaySeconds(model.remaining))
            .opacity(engine.isPaused ? 0.55 : 1)

            Spacer(minLength: 12)

            if engine.isIdle {
                HStack(spacing: 8) {
                    if !engine.isFresh {
                        CircleIconButton(systemName: "forward.end.fill", size: 36, iconSize: 12, help: "Skip to \(engine.nextPhase.title)") {
                            model.skip()
                        }
                        CircleIconButton(systemName: "stop.fill", size: 36, iconSize: 12, help: "Reset") {
                            model.stop()
                        }
                    }
                    CapsuleButton(title: model.startTitle, systemName: "play.fill", prominent: true, height: 44) {
                        model.startOrResume()
                    }
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                HStack(spacing: 8) {
                    CapsuleButton(title: "+5", height: 36) { model.extendFiveMinutes() }
                        .help("Add 5 minutes to this \(engine.phase.title.lowercased())")
                    CircleIconButton(systemName: "forward.end.fill", size: 36, iconSize: 12, help: "Skip to \(engine.nextPhase.title)") {
                        model.skip()
                    }
                    CircleIconButton(
                        systemName: engine.isRunning ? "pause.fill" : "play.fill",
                        size: 48, iconSize: 17,
                        help: engine.isRunning ? "Pause (Space)" : "Resume (Space)"
                    ) {
                        model.togglePause()
                    }
                    CircleIconButton(systemName: "stop.fill", size: 36, iconSize: 12, help: "Stop and reset") {
                        model.stop()
                    }
                }
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(Theme.quickSpring, value: engine.isIdle)
    }
}

/// "End day" capsule. The first click asks "End day?", the second ends it, so a stray click can't end a round.
struct EndDayButton: View {
    var action: () -> Void
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _armed = SwiftUICore.State(wrappedValue: false)
    private var armed: Bool { get { _armed.wrappedValue } nonmutating set { _armed.wrappedValue = newValue } }

    init(action: @escaping () -> Void) { self.action = action }

    var body: some View {
        CapsuleButton(title: armed ? "End day? Click again" : "End day", tint: armed ? Theme.warning : .white, height: 30) {
            if armed {
                armed = false
                action()
            } else {
                withAnimation(Theme.quickSpring) { armed = true }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    withAnimation(Theme.quickSpring) { armed = false }
                }
            }
        }
        .help("Save this round, reset the timer, and see today's totals")
    }
}

/// Segmented capsule tab bar with a sliding highlight.
struct PanelTabBar: View {
    @Binding var selection: PanelTab
    var taskCount: Int
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases) { tab in
                Button {
                    withAnimation(Theme.quickSpring) { selection = tab }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.title)
                        if tab == .tasks && taskCount > 0 {
                            Text("\(taskCount)")
                                .font(Theme.text(10, .bold).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.white.opacity(selection == tab ? 0.2 : 0.1)))
                        }
                    }
                    .font(Theme.text(12.5, .semibold))
                    .foregroundStyle(selection == tab ? Theme.primaryText : Theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background {
                        if selection == tab {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .matchedGeometryEffect(id: "tab-highlight", in: namespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .overlay(Capsule().strokeBorder(Theme.hairline))
    }
}
#endif
