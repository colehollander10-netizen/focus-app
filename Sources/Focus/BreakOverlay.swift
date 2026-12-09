#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

/// Covers every screen with the break countdown while a break runs (Settings › Timer › Full-screen breaks).
/// Esc hides it for the rest of that break; pausing hides it until the break resumes.
@MainActor
final class BreakOverlayController {
    private let model: AppModel
    private var windows: [OverlayWindow] = []
    private var cancellables = Set<AnyCancellable>()
    /// The break the user hid with Esc, identified by its start time.
    private var hiddenBreak: Date?
    private var currentBreak: Date?
    private var pendingShow: DispatchWorkItem?

    init(model: AppModel) {
        self.model = model
        // Waits while the round recap is up, so its Done / Keep going question isn't hidden behind the overlay.
        Publishers.CombineLatest3(model.$engine, model.$settings.map(\.fullscreenBreaks).removeDuplicates(),
                                  model.$recap.map { $0 != nil }.removeDuplicates())
            .map { engine, enabled, recapShowing -> Date? in
                enabled && !recapShowing && engine.phase != .focus && engine.isRunning ? engine.phaseStartedAt : nil
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] start in self?.breakChanged(start) }
            .store(in: &cancellables)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.windows.isEmpty else { return }
                self.removeWindows()
                self.show()
            }
        }
    }

    private func breakChanged(_ start: Date?) {
        currentBreak = start
        pendingShow?.cancel()
        pendingShow = nil
        guard let start, start != hiddenBreak else { hide(); return }
        guard windows.isEmpty else { return }
        // A round's end changes the timer a moment before the recap appears. Wait a beat before showing,
        // so the overlay doesn't flash up and straight back down. Hiding never waits.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.currentBreak == start, self.windows.isEmpty else { return }
            self.show()
        }
        pendingShow = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func show() {
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.12 : 0.45
        for screen in NSScreen.screens {
            let window = OverlayWindow(screen: screen)
            window.onCancel = { [weak self] in self?.hideForThisBreak() }
            let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: screen.frame.size))
            effect.material = .fullScreenUI
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: BreakOverlayView(onHide: { [weak self] in self?.hideForThisBreak() })
                .environmentObject(model))
            host.frame = effect.bounds
            host.autoresizingMask = [.width, .height]
            effect.addSubview(host)
            window.contentView = effect
            window.alphaValue = 0
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                window.animator().alphaValue = 1
            }
            windows.append(window)
        }
        // Key on the screen with the mouse, so Esc works without clicking first.
        let mouse = NSEvent.mouseLocation
        (windows.first { $0.frame.contains(mouse) } ?? windows.first)?.makeKey()
    }

    private func hide() {
        guard !windows.isEmpty else { return }
        let closing = windows
        windows = []
        // A click during the fade must not reach Skip Break after the break is already over.
        for w in closing { w.ignoresMouseEvents = true }
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.1 : 0.3
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            for w in closing { w.animator().alphaValue = 0 }
        }, completionHandler: {
            for w in closing { w.orderOut(nil) }
        })
    }

    private func removeWindows() {
        for w in windows { w.orderOut(nil) }
        windows = []
    }

    private func hideForThisBreak() {
        hiddenBreak = currentBreak
        hide()
    }
}

/// Borderless panel above the menu bar and the pill. Takes key so Esc reaches it, without activating Focus.
private final class OverlayWindow: NSPanel {
    var onCancel: (() -> Void)?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private struct BreakOverlayView: View {
    @EnvironmentObject var model: AppModel
    var onHide: () -> Void

    private static let prompts = [
        "Stand up and stretch.",
        "Look at something far away.",
        "Get a glass of water.",
        "Take a few slow breaths.",
        "Walk around for a minute.",
    ]

    var body: some View {
        let isLong = model.phase == .longBreak
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(model.accent).frame(width: 8, height: 8)
                Text(isLong ? "Long break" : "Short break")
                    .font(Theme.text(17, .semibold))
                    .foregroundStyle(model.accent)
            }
            Text(TimeText.clock(model.remaining))
                .font(.system(size: 132, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Theme.primaryText)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy(duration: 0.3), value: TimeText.displaySeconds(model.remaining))
                .padding(.top, 6)
            Text(isLong ? "Set complete. Step away from the screen." : prompt)
                .font(Theme.text(20, .medium))
                .foregroundStyle(Theme.secondaryText)
            Text(nextLine)
                .font(Theme.text(14))
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(1)
                .padding(.top, 10)
            HStack(spacing: 10) {
                CapsuleButton(title: "Skip Break", systemName: "forward.end.fill", height: 34) { model.skipBreak() }
                CapsuleButton(title: "Hide", height: 34, action: onHide)
            }
            .padding(.top, 34)
            Text("Esc hides this for the rest of the break")
                .font(Theme.caption)
                .foregroundStyle(Theme.tertiaryText)
                .padding(.top, 10)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.35))
    }

    /// Same prompt for the whole break, a different one next break.
    private var prompt: String {
        let seed = Int(model.engine.phaseStartedAt?.timeIntervalSince1970 ?? 0) / 60
        return Self.prompts[abs(seed) % Self.prompts.count]
    }

    private var nextLine: String {
        let end = AppModel.clockFormatter.string(from: model.now.addingTimeInterval(model.remaining))
        let engine = model.engine
        let next = engine.phase == .longBreak ? 1 : min(engine.round + 1, engine.config.rounds)
        let lead = engine.config.autoStartFocus ? "Round \(next) starts at \(end)" : "Break ends at \(end)"
        guard let task = model.tasks.focusTitle else { return lead }
        return "\(lead) · \(task)"
    }
}
#endif
