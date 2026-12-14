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
        Publishers.CombineLatest4(model.$engine, model.$settings.map(\.fullscreenBreaks).removeDuplicates(),
                                  model.$recap.map { $0 != nil }.removeDuplicates(), model.$eyeRestUntil)
            .map { engine, enabled, recapShowing, rest -> Date? in
                if engine.phase == .focus { return engine.isRunning ? rest : nil }
                return enabled && !recapShowing && engine.phase != .focus && engine.isRunning ? engine.phaseStartedAt : nil
            }
            .combineLatest(model.$quiet)
            .map { start, quiet in quiet ? nil : start }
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
        if model.eyeRestUntil != nil { model.skipEyeRest() }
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
        "Let your shoulders drop.",
        "Look out the window for a moment.",
        "Stand up and stretch.",
        "Look at something far away.",
        "Get a glass of water.",
        "Take a few slow breaths.",
        "Walk around for a minute.",
    ]

    var body: some View {
        if let end = model.eyeRestUntil {
            VStack(spacing: 16) {
                Image(systemName: "eye").font(.system(size: 34)).foregroundStyle(Theme.breakBlue)
                Text("Look at something far away").font(.title2)
                Text(TimeText.clock(min(20, end.timeIntervalSince(model.now))))
                    .font(.system(size: 80, weight: .medium, design: .rounded).monospacedDigit())
                Text("Your focus timer is still running.").foregroundStyle(Theme.secondaryText)
                CapsuleButton(title: "Skip eye rest", height: 34, action: onHide)
                    .keyboardShortcut(.cancelAction)
            }
            .foregroundStyle(Theme.primaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.58))
        } else if model.phase.isBreak {
            breakContent
        }
    }

    private var breakContent: some View {
        let isLong = model.phase == .longBreak
        return VStack(spacing: 0) {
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
            if model.settings.breakSuggestions {
                Text(prompt)
                    .font(Theme.text(20, .medium))
                    .foregroundStyle(Theme.primaryText.opacity(0.8))
            }
            Text(nextLine)
                .font(Theme.text(14))
                .foregroundStyle(Theme.secondaryText)
                .lineLimit(1)
                .padding(.top, 10)
            HStack(spacing: 10) {
                if let saved = model.recovery {
                    CapsuleButton(title: saved.natural ? "5 more minutes of focus" : "Undo break",
                                  systemName: "arrow.uturn.backward", height: 34) { model.restoreRound() }
                        .keyboardShortcut("r", modifiers: .command)
                        .help("Return to focus (⌘R)")
                }
                CapsuleButton(title: "Skip break", systemName: "forward.end.fill", height: 34) { model.skipBreak() }
                Button("Hide", action: onHide)
                    .buttonStyle(.plain)
                    .font(Theme.title)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .hoverHighlight(cornerRadius: 17)
            }
            .padding(.top, 34)
            Text("Press Esc to hide this break")
                .font(Theme.body)
                .foregroundStyle(Theme.secondaryText)
                .padding(.top, 10)
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            switch model.settings.comfort.scene {
            case .desktop:
                Color.black.opacity(0.35)
            case .twilight:
                LinearGradient(colors: [Color(red: 0.06, green: 0.1, blue: 0.21), Color(red: 0.23, green: 0.2, blue: 0.4),
                                        Color(red: 0.16, green: 0.31, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .sunrise:
                LinearGradient(colors: [Color(red: 0.19, green: 0.15, blue: 0.29), Color(red: 0.38, green: 0.22, blue: 0.29),
                                        Color(red: 0.69, green: 0.39, blue: 0.28)], startPoint: .top, endPoint: .bottomTrailing)
            case .photo:
                if let photo = model.breakPhoto {
                    GeometryReader { frame in
                        Image(nsImage: photo).resizable().scaledToFill()
                            .frame(width: frame.size.width, height: frame.size.height).clipped()
                            .overlay(Color.black.opacity(0.55))
                    }
                } else { Color.black.opacity(0.35) }
            }
        }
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
