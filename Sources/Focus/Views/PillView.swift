#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// Liquid Glass pill under the menu bar while a session is going: phase ring · countdown · round dots · pause · expand.
struct PillView: View {
    @EnvironmentObject var model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let engine = model.engine
        let stage = model.nudgeStage
        let compact = model.settings.comfort.compact && !model.pillHovered && !model.isExpanded && !model.showLastMinute
        HStack(spacing: compact ? 7 : 10) {
            PhaseGlyph(phase: engine.phase, accent: model.accent, progress: model.showCompletion ? 1 : model.progress,
                       size: 24, warning: stage >= .drifting, completed: model.showCompletion)
                .animation(Theme.quickSpring, value: model.showCompletion)

            Text(TimeText.clock(model.remaining))
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(engine.isPaused ? Theme.paused : Theme.primaryText)
                .contentTransition(.numericText(value: model.remaining.rounded(.up)))
                .modifier(CountdownInteraction())
                .animation(.snappy(duration: 0.25), value: TimeText.displaySeconds(model.remaining))

            if !compact {
                if model.showLastMinute {
                    HStack(spacing: 4) {
                        CapsuleButton(title: "+5 min", height: 26) { model.extendFocus() }
                            .fixedSize()
                            .help(model.extensionPreview)
                        CircleIconButton(systemName: "cup.and.saucer.fill", size: 26, iconSize: 13,
                                         help: "Break now") {
                            model.takeBreakNow()
                        }
                    }
                    .transition(.opacity)
                } else {
                    RoundDots(
                        total: model.rounds,
                        completed: engine.completedRounds,
                        currentProgress: model.progress,
                        inFocus: engine.phase == .focus && !engine.isIdle,
                        accent: model.accent)
                    PillFriends()
                }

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
        }
        .padding(.leading, 8)
        .padding(.trailing, compact ? 12 : 6)
        .frame(height: Theme.pillHeight)
        .glassSurface(
            cornerRadius: Theme.pillHeight / 2,
            tint: stage >= .drifting ? (stage == .angry ? Theme.glassAngry : Theme.glassWarn) : (engine.phase.isBreak ? model.accent.opacity(0.12) : .clear),
            border: stage >= .drifting ? Theme.warning.opacity(0.7) : Theme.hairline,
            palette: model.settings.comfort.palette)
        .overlay {
            if !engine.isIdle && !model.settings.comfort.compact {
                let ring = Capsule().inset(by: 1).trim(from: 0, to: model.showCompletion ? 1 : model.progress)
                    .stroke((model.showCompletion ? Theme.focusGreen : model.accent).opacity(0.65),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .animation(Theme.spring, value: model.progress)
                    .allowsHitTesting(false)
                if engine.isPaused && !reduceMotion {
                    ring.phaseAnimator([false, true]) { view, dim in
                        view.opacity(dim ? 0.35 : 1)
                    } animation: { _ in .easeInOut(duration: 2) }
                } else {
                    ring
                }
            }
        }
        .contentShape(Capsule())
        .onHover { inside in
            withAnimation(Theme.quickSpring) { model.pillHovered = inside }
        }
        .overlay(alignment: model.stageLayout.panelAbove ? .bottom : .top) {
            if model.pillHovered && !model.isExpanded && !model.presenting {
                VStack(spacing: 3) {
                    if let task = model.tasks.focusTitle {
                        Text(task).font(Theme.bodyMedium).lineLimit(1)
                    }
                    Text(model.nextTransitionText).font(Theme.captionMedium).foregroundStyle(.white.opacity(0.8))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: 236)
                .glassSurface(cornerRadius: 14, palette: model.settings.comfort.palette)
                .offset(y: model.stageLayout.panelAbove ? -48 : 48)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .onTapGesture { model.toggleExpanded() }
        // Drag anywhere on the pill to move it. The controller moves the window and saves the spot.
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in model.onPillDrag?(.changed) }
            .onEnded { _ in model.onPillDrag?(.ended) })
        .contextMenu { PillMenu() }
        .modifier(ShakeEffect(shakes: CGFloat(model.angerPulse)))
        .animation(.easeInOut(duration: 0.5), value: model.angerPulse)
        .animation(Theme.quickSpring, value: stage)
        .animation(Theme.quickSpring, value: model.showLastMinute)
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
        if engine.phase == .focus && !engine.isIdle {
            Button("Add 5 Minutes") { model.extendFiveMinutes() }
            Button("Break Now") { model.takeBreakNow() }
        } else {
            Button("Skip to \(engine.nextPhase.title)") { model.skip() }
        }
        Button("Stop") { model.stop() }.disabled(engine.isFresh)
        Divider()
        Button("Presentation Mode") { model.manualPresentation = true }
        Button(model.settings.comfort.compact ? "Use regular size" : "Use compact size") {
            model.toggleCompactPill()
        }
        Button(model.settings.pillHotKey == .none ? "Hide pill" : "Hide pill (\(model.settings.pillHotKey.title))") { model.togglePillHidden() }
        Button("Reset Position") { model.resetPillPosition() }.disabled(model.settings.pillCenter == nil)
        Divider()
        Button("Keyboard shortcuts…") { SettingsWindowController.shared.show(pane: .shortcuts) }
        Button("Settings…") { SettingsWindowController.shared.show() }
        Button("Quit Focus") { NSApp.terminate(nil) }
    }
}

#endif
