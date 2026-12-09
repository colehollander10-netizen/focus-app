#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// The panel under the menu bar item (or the pill): timer on top, the round's task, then tabs.
struct ExpandedPanelView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            timerRow.padding(.top, 10)
            HStack {
                Text(model.doneText)
                Spacer()
                Text(model.nextTransitionText)
            }
            .font(Theme.caption)
            .foregroundStyle(Theme.tertiaryText)
            .padding(.top, 2)

            SegmentedProgressBar(
                total: model.rounds,
                completed: model.engine.completedRounds,
                currentProgress: model.progress,
                inFocus: model.engine.phase == .focus && !model.engine.isIdle)
                .padding(.top, 8)

            TaskSlot().padding(.top, 12)

            PanelTabBar(selection: $model.selectedTab, taskCount: model.tasks.openCount,
                        friendsFocusing: model.friendsFocusingCount)
                .padding(.top, 12)

            Group {
                switch model.selectedTab {
                case .session: SessionTabView()
                case .tasks: TasksTabView()
                case .friends: FriendsTabView()
                case .stats: StatsTabView()
                case .history: HistoryTabView()
                }
            }
            .frame(height: Theme.tabContentHeight, alignment: .top)
            .padding(.top, 10)
            .transition(.opacity)
            .id(model.selectedTab)
        }
        .padding(Theme.panelPadding)
        .frame(width: Theme.panelWidth)
        .glassSurface(cornerRadius: Theme.panelCorner)
        .animation(Theme.quickSpring, value: model.selectedTab)
    }

    private var header: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(model.engine.isFresh ? Theme.tertiaryText : model.accent)
                    .frame(width: 6, height: 6)
                Text(model.headerTitle)
                    .font(Theme.captionMedium)
                    .foregroundStyle(Theme.secondaryText)
                    .contentTransition(.interpolate)
                    .animation(Theme.quickSpring, value: model.headerTitle)
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 22)
            .background(Capsule().fill(Theme.fill))

            Spacer()

            if model.canEndDay {
                EndDayButton { model.endDay() }
                    .transition(.opacity)
            }
            CircleIconButton(systemName: "gearshape", size: 22, iconSize: 12, filled: false,
                             foreground: Theme.secondaryText, help: "Settings (⌘,)") {
                SettingsWindowController.shared.show()
            }
        }
        .frame(height: 22)
    }

    private var timerRow: some View {
        let parts = TimeText.clockParts(model.remaining)
        let engine = model.engine
        return HStack(alignment: .center, spacing: 0) {
            // Minutes lead; seconds sit smaller and dimmer beside them, so the time reads at a glance.
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(parts.major)
                    .font(.system(size: 46, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.primaryText)
                Text(parts.minor)
                    .font(.system(size: 24, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
            }
            .kerning(-0.5)
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy(duration: 0.3), value: TimeText.displaySeconds(model.remaining))
            .opacity(engine.isPaused ? 0.5 : 1)

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                if engine.isIdle {
                    if !engine.isFresh { moreMenu }
                    CapsuleButton(title: model.startTitle, systemName: "play.fill", prominent: true, height: 28) {
                        model.startOrResume()
                    }
                } else {
                    moreMenu
                    CapsuleButton(title: "Stop", systemName: "stop.fill", height: 28) {
                        model.stop()
                    }
                    .help("Stop and reset")
                    CircleIconButton(
                        systemName: engine.isRunning ? "pause.fill" : "play.fill",
                        size: 28, iconSize: 11, foreground: .black, background: .white,
                        help: engine.isRunning ? "Pause (Space)" : "Resume (Space)"
                    ) {
                        model.togglePause()
                    }
                }
            }
            .transition(.opacity)
        }
        .animation(Theme.quickSpring, value: engine.isIdle)
    }

    /// Less frequent controls: +5 minutes, skip, reset.
    private var moreMenu: some View {
        let engine = model.engine
        return Menu {
            if !engine.isIdle {
                Button("Add 5 Minutes") { model.extendFiveMinutes() }
            }
            Button("Skip to \(engine.nextPhase.title)") { model.skip() }
            if engine.isIdle && !engine.isFresh {
                Divider()
                Button("Reset Session") { model.stop() }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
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
        Button {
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
        } label: {
            Text(armed ? "End day? Click again" : "End day")
                .font(Theme.captionMedium)
                .foregroundStyle(armed ? Theme.warning : Theme.secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(Capsule().fill(armed ? Theme.warning.opacity(0.14) : Color.clear))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .help("Save this round, reset the timer, and see today's totals")
    }
}

/// Segmented tab bar with a sliding highlight, sized like a native small segmented control.
struct PanelTabBar: View {
    @Binding var selection: PanelTab
    var taskCount: Int
    var friendsFocusing: Int
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PanelTab.allCases) { tab in
                Button {
                    withAnimation(Theme.quickSpring) { selection = tab }
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.title)
                        badge(for: tab)
                    }
                    .font(Theme.text(11.5, .medium))
                    .foregroundStyle(selection == tab ? Theme.primaryText : Theme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .background {
                        if selection == tab {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(0.13))
                                .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                                .matchedGeometryEffect(id: "tab-highlight", in: namespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous).fill(Color.black.opacity(0.22)))
    }

    @ViewBuilder
    private func badge(for tab: PanelTab) -> some View {
        if tab == .tasks && taskCount > 0 {
            Text("\(taskCount)")
                .font(Theme.text(10, .medium).monospacedDigit())
                .foregroundStyle(Theme.tertiaryText)
        } else if tab == .friends && friendsFocusing > 0 {
            // A friend is in a focus round right now.
            Circle().fill(Theme.focusGreen).frame(width: 5, height: 5)
        }
    }
}
#endif
