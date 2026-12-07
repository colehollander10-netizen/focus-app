#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// The always-visible capsule: glyph · countdown · round dots · pause · expand chevron.
struct PillView: View {
    @EnvironmentObject var model: AppModel
    // CLT workaround for @State (see CLTStateCompat.swift)
    private var _pulse = SwiftUICore.State(wrappedValue: false)
    private var pulse: Bool { get { _pulse.wrappedValue } nonmutating set { _pulse.wrappedValue = newValue } }

    var body: some View {
        let warn = model.isDistracted
        let engine = model.engine
        HStack(spacing: 10) {
            PhaseGlyph(phase: engine.phase, progress: model.progress, warning: warn)

            Text(TimeText.clock(model.remaining))
                .font(Theme.rounded(16, .medium).monospacedDigit())
                .foregroundStyle(engine.isPaused ? Theme.secondaryText : Theme.primaryText)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.25), value: TimeText.displaySeconds(model.remaining))

            if warn && model.settings.nudgeOnDistraction, let activity = model.currentActivity {
                HStack(spacing: 5) {
                    Image(systemName: "eye.trianglebadge.exclamationmark.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(activity.name)
                        .font(Theme.rounded(12, .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 110)
                }
                .foregroundStyle(Theme.warning)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .help("You've been on \(activity.name) for a while. Back to it?")
            } else if engine.isPaused {
                Text("Paused")
                    .font(Theme.rounded(11, .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.fill))
                    .transition(.opacity)
            }

            RoundDots(
                total: model.rounds,
                completed: engine.completedRounds,
                currentProgress: model.progress,
                inFocus: engine.phase == .focus && !engine.isIdle,
                accent: model.accent)
                .padding(.horizontal, 2)

            HStack(spacing: 4) {
                CircleIconButton(
                    systemName: engine.isRunning ? "pause.fill" : "play.fill",
                    size: 28, iconSize: 11,
                    help: engine.isRunning ? "Pause (Space)" : (engine.isIdle ? model.startTitle : "Resume")
                ) {
                    model.togglePause()
                }
                CircleIconButton(
                    systemName: "chevron.down",
                    size: 28, iconSize: 11, filled: false,
                    help: model.isExpanded ? "Collapse (Esc)" : "Expand"
                ) {
                    model.toggleExpanded()
                }
                .rotationEffect(.degrees(model.isExpanded ? 180 : 0))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 8)
        .frame(height: Theme.pillHeight)
        .glassSurface(
            cornerRadius: Theme.pillHeight / 2,
            tint: warn ? Theme.warning.opacity(pulse ? 0.30 : 0.10) : .clear,
            border: warn ? Theme.warning.opacity(pulse ? 0.9 : 0.45) : Theme.hairline)
        .scaleEffect(warn && pulse ? 1.02 : 1)
        .contentShape(Capsule())
        .onTapGesture { model.toggleExpanded() }
        .contextMenu { PillMenu().environmentObject(model) }
        .animation(Theme.quickSpring, value: warn)
        .animation(Theme.quickSpring, value: engine.isPaused)
        .onChange(of: warn) { _, isWarn in
            if isWarn {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { pulse = false }
            }
        }
        .onAppear {
            if warn { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }
}

/// Right-click menu on the pill (backup controls).
struct PillMenu: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let engine = model.engine
        if engine.isIdle {
            Button(model.startTitle) { model.startOrResume() }
        } else {
            Button(engine.isRunning ? "Pause" : "Resume") { model.togglePause() }
        }
        Button("Skip to \(engine.nextPhase.title)") { model.skip() }
        Button("Stop") { model.stop() }
            .disabled(engine.isFresh)
        Divider()
        Button(model.isExpanded ? "Collapse Panel" : "Expand Panel") { model.toggleExpanded() }
        Button("Settings…") { SettingsWindowController.shared.show() }
        Divider()
        Button("Quit Focus") { NSApp.terminate(nil) }
    }
}
#endif
