#if canImport(AppKit)
import AppKit
import FocusCore
import SwiftUI

/// The menu bar item: a phase ring plus the countdown. Highlights distractions in amber.
struct MenuBarLabelView: View {
    @EnvironmentObject var model: AppModel
    var onSizeChange: @MainActor (CGSize) -> Void

    var body: some View {
        Group {
            if model.presenting { Image(systemName: "display").accessibilityLabel("Presentation Mode") }
            else { content }
        }
            .fixedSize()
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { onSizeChange(geo.size) }
                        .onChange(of: geo.size) { _, newSize in onSizeChange(newSize) }
                }
            )
    }

    /// Idle: just the ring icon, like any menu bar extra. In a session: a dark capsule in the style of
    /// the reference pill (ring · countdown · round dots) that turns amber when you drift.
    private var content: some View {
        let engine = model.engine
        let stage = model.nudgeStage
        let inSession = !engine.isFresh
        return HStack(spacing: 6) {
            MenuBarRing(
                progress: model.showCompletion ? 1 : (inSession ? model.progress : 0),
                color: model.showCompletion ? Theme.focusGreen : (stage >= .callout ? .white : ringColor(stage)),
                // Idle: one crisp monochrome mark (full ring + center dot), like a system extra.
                track: inSession ? Color.white.opacity(0.28) : Color.primary,
                lineWidth: inSession ? 1.8 : 1.5,
                symbol: model.showCompletion ? "checkmark" : symbol,
                symbolColor: inSession ? .white : .primary)
            if inSession {
                Text(TimeText.clock(model.remaining))
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(stage == .drifting ? Theme.warning : .white)
                    .opacity(engine.isPaused ? 0.6 : 1)
                if stage < .callout {
                    MenuBarRoundDots(
                        total: model.rounds,
                        completed: engine.completedRounds,
                        progress: model.progress,
                        inFocus: engine.phase == .focus && !engine.isIdle)
                        .padding(.trailing, 1)
                }
            }
            if stage < .callout {
                MenuBarFriends()
            }
        }
        .padding(.leading, inSession ? 3 : 2)
        .padding(.trailing, inSession ? 8 : 2)
        .frame(height: 20)
        .background(
            Capsule()
                .fill(capsuleColor(stage))
                .overlay(Capsule().strokeBorder(Color.white.opacity(stage >= .callout ? 0 : 0.10)))
                .opacity(inSession ? 1 : 0))
        .modifier(ShakeEffect(shakes: CGFloat(model.angerPulse)))
        .animation(.easeInOut(duration: 0.5), value: model.angerPulse)
        .animation(Theme.quickSpring, value: stage)
        .animation(Theme.quickSpring, value: inSession)
        .padding(.horizontal, 2)
    }

    private func capsuleColor(_ stage: NudgeStage) -> Color {
        switch stage {
        case .none, .drifting: return Color(white: 0.16).opacity(0.92)
        case .callout: return Color(red: 0.37, green: 0.27, blue: 0.16)
        case .angry: return Color(red: 0.47, green: 0.32, blue: 0.14)
        }
    }

    /// nil draws the center dot: the app's mark when idle and during focus.
    private var symbol: String? {
        let engine = model.engine
        if model.nudgeStage >= .drifting { return "exclamationmark" }
        if engine.isPaused { return "pause.fill" }
        switch engine.phase {
        case .focus: return nil
        case .shortBreak: return "cup.and.saucer.fill"
        case .longBreak: return "leaf.fill"
        }
    }

    private func ringColor(_ stage: NudgeStage) -> Color {
        stage == .drifting ? Theme.warning : model.accent
    }

}

/// Small progress ring with a glyph, sized for the menu bar.
struct MenuBarRing: View {
    var progress: Double
    var color: Color
    var track: Color
    var lineWidth: CGFloat = 1.8
    var symbol: String?
    var symbolColor: Color

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(track, lineWidth: lineWidth)
            if progress > 0 {
                Circle()
                    .inset(by: lineWidth / 2)
                    .trim(from: 0, to: min(progress, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 7, weight: .black))
                    .foregroundStyle(symbolColor)
            } else {
                Circle().fill(symbolColor).frame(width: 4.5, height: 4.5)
            }
        }
        .frame(width: 15, height: 15)
    }
}

/// ●●▬• for the menu bar: done, current (fills with progress), upcoming.
struct MenuBarRoundDots: View {
    var total: Int
    var completed: Int
    var progress: Double
    var inFocus: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(total, 1), id: \.self) { i in
                if i < completed {
                    Circle().fill(Color.white).frame(width: 4, height: 4)
                } else if i == completed && inFocus {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.3))
                        Capsule().fill(Color.white).frame(width: max(4, 11 * progress))
                    }
                    .frame(width: 11, height: 4)
                } else {
                    Circle().fill(Color.white.opacity(0.3)).frame(width: 4, height: 4)
                }
            }
        }
    }
}

/// Horizontal shake; each increment of `shakes` plays one wobble.
struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 3.5 * sin(shakes * .pi * 6), y: 0))
    }
}
#endif
