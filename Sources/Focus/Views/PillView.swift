#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Liquid Glass pill under the menu bar while a session is going: phase ring · countdown · round dots · pause · expand.
struct PillView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let engine = model.engine
        let stage = model.nudgeStage
        HStack(spacing: 10) {
            PhaseGlyph(phase: engine.phase, progress: model.progress, size: 24, warning: stage >= .drifting)

            Text(TimeText.clock(model.remaining))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(engine.isPaused ? Theme.secondaryText : Theme.primaryText)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.25), value: TimeText.displaySeconds(model.remaining))

            RoundDots(
                total: model.rounds,
                completed: engine.completedRounds,
                currentProgress: model.progress,
                inFocus: engine.phase == .focus && !engine.isIdle,
                accent: model.accent)

            PillFriends()

            HStack(spacing: 2) {
                CircleIconButton(
                    systemName: engine.isRunning ? "pause.fill" : "play.fill",
                    size: 26, iconSize: 10,
                    help: engine.isRunning ? "Pause" : "Resume"
                ) { model.togglePause() }
                CircleIconButton(
                    // Points toward where the panel opens: down under a top pill, up over a bottom one.
                    systemName: model.stageLayout.panelAbove ? "chevron.up" : "chevron.down",
                    size: 26, iconSize: 10, filled: false,
                    help: model.isExpanded ? "Close" : "Open Focus"
                ) { model.toggleExpanded() }
                .rotationEffect(.degrees(model.isExpanded ? 180 : 0))
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .frame(height: Theme.pillHeight)
        .glassSurface(
            cornerRadius: Theme.pillHeight / 2,
            tint: stage >= .drifting ? (stage == .angry ? Theme.glassAngry : Theme.glassWarn) : .clear,
            border: stage >= .drifting ? (stage == .angry ? Theme.angry : Theme.warning).opacity(0.7) : Theme.hairline)
        .contentShape(Capsule())
        .help(model.hoverText)
        .onTapGesture { model.toggleExpanded() }
        // Drag anywhere on the pill to move it. The controller moves the window and saves the spot.
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in model.onPillDrag?(.changed) }
            .onEnded { _ in model.onPillDrag?(.ended) })
        .contextMenu { PillMenu() }
        .modifier(ShakeEffect(shakes: CGFloat(model.angerPulse)))
        .animation(.easeInOut(duration: 0.5), value: model.angerPulse)
        .animation(Theme.quickSpring, value: stage)
    }
}

/// Right-click menu on the pill (in floating-pill mode there's no menu bar item to hold these).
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
        Button("Stop") { model.stop() }.disabled(engine.isFresh)
        Divider()
        Button("Hide Pill (\(model.settings.pillHotKey.title))") { model.togglePillHidden() }
        Button("Reset Position") { model.resetPillPosition() }.disabled(model.settings.pillCenter == nil)
        Divider()
        Button("Settings…") { SettingsWindowController.shared.show() }
        Button("Quit Focus") { NSApp.terminate(nil) }
    }
}

#endif
