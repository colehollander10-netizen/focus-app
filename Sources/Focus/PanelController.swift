#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

/// Borderless, non-activating, always-on-top panel that hosts the pill and the expanded card.
final class FloatingPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 90),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // SwiftUI draws the shadows
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        // Only take keyboard focus when a text field needs it (or we ask explicitly),
        // so clicking the pill never steals typing from the app you're working in.
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that accepts the first click, so buttons work without first focusing the panel.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the floating panel: sizing, positioning, keyboard shortcuts and visibility.
@MainActor
final class PanelController: NSObject {
    let panel = FloatingPanel()
    private let model: AppModel
    private var cancellables = Set<AnyCancellable>()
    private var contentSize = CGSize(width: 320, height: 90)
    private var pendingShrink: Task<Void, Never>?
    private var keyMonitor: Any?

    init(model: AppModel) {
        self.model = model
        super.init()

        let root = PanelRootView(onSizeChange: { [weak self] size in self?.contentSizeChanged(size) })
            .environmentObject(model)
        let host = FirstMouseHostingView(rootView: AnyView(root))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        model.$isExpanded
            .removeDuplicates()
            .sink { [weak self] expanded in self?.expandedChanged(expanded) }
            .store(in: &cancellables)

        model.$settings
            .map { ($0.pillPosition, $0.showPill) }
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] _ in
                // Defer one runloop so `model.settings` reflects the new value.
                Task { @MainActor [weak self] in self?.layout(animated: false) }
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        installKeyMonitor()
        layout(animated: false)
    }

    // MARK: - Visibility

    private var shouldShow: Bool { model.settings.showPill || model.isExpanded }

    func show() {
        layout(animated: false)
        panel.orderFrontRegardless()
    }

    /// Global hotkey: expand and take keyboard focus, or collapse.
    func toggleFromHotKey() {
        if model.isExpanded {
            model.setExpanded(false)
        } else {
            model.setExpanded(true)
            panel.orderFrontRegardless()
            panel.makeKey()
        }
    }

    /// Note: `$isExpanded` fires in willSet, so use the `expanded` argument, not `model.isExpanded`.
    private func expandedChanged(_ expanded: Bool) {
        let visibleAfter = model.settings.showPill || expanded
        if expanded {
            pendingShrink?.cancel()
            panel.orderFrontRegardless()
            // Take key so Space / Esc work immediately.
            panel.makeKey()
            return
        }
        relinquishKeyFocus(stayVisible: visibleAfter)
        if !visibleAfter {
            // Let the collapse animation play, then hide.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 420_000_000)
                guard let self, !self.shouldShow else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    /// Hand keyboard focus back to the app the user was working in.
    private func relinquishKeyFocus(stayVisible: Bool) {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        // When hiding entirely, the delayed orderOut drops key status after the animation.
        guard stayVisible else { return }
        // Re-ordering a non-activating panel returns key focus to the active app's window.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }

    // MARK: - Layout

    private func contentSizeChanged(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let shrinking = size.height < contentSize.height - 0.5
        contentSize = size
        pendingShrink?.cancel()
        if shrinking {
            // Keep the window big until the collapse animation finishes, or it would clip.
            pendingShrink = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                self?.layout(animated: false)
            }
        } else {
            layout(animated: false)
        }
    }

    @objc private func screensChanged() {
        layout(animated: false)
    }

    private var targetScreen: NSScreen? {
        // The screen with the menu bar is the natural home for a top-of-screen pill.
        NSScreen.screens.first ?? NSScreen.main
    }

    func layout(animated: Bool) {
        guard let screen = targetScreen else { return }
        let size = CGSize(width: ceil(contentSize.width), height: ceil(contentSize.height))
        let visible = screen.visibleFrame
        let full = screen.frame
        let top = visible.maxY - 2
        let x: CGFloat
        switch model.settings.pillPosition {
        case .topCenter: x = full.midX - size.width / 2
        case .topLeft: x = visible.minX + 8
        case .topRight: x = visible.maxX - size.width - 8
        }
        let frame = NSRect(x: round(x), y: round(top - size.height), width: size.width, height: size.height)
        if panel.frame != frame {
            panel.setFrame(frame, display: true, animate: animated)
        }
        if shouldShow {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible && !model.isExpanded {
            panel.orderOut(nil)
        }
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread. Return a Bool (Sendable) out of the isolated scope.
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                return self.handleKey(event) == nil
            }
            return swallow ? nil : event
        }
    }

    /// Space toggles pause, Esc collapses (or ends text editing first). Returns nil to swallow.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel else { return event }
        let editingText = panel.firstResponder is NSText
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // Esc
            if editingText {
                panel.makeFirstResponder(nil)
            } else {
                model.setExpanded(false)
            }
            return nil
        case 49 where !editingText && flags.isEmpty: // Space
            model.togglePause()
            return nil
        default:
            if !editingText, flags == .command, event.charactersIgnoringModifiers == "," {
                SettingsWindowController.shared.show()
                return nil
            }
            return event
        }
    }
}

/// SwiftUI root: pill on top, card dropping down beneath it. Reports its natural size to the controller.
struct PanelRootView: View {
    @EnvironmentObject var model: AppModel
    var onSizeChange: @MainActor (CGSize) -> Void

    var body: some View {
        content
            .fixedSize()
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { onSizeChange(geo.size) }
                        .onChange(of: geo.size) { _, newSize in onSizeChange(newSize) }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .environment(\.colorScheme, .dark)
    }

    private var content: some View {
        VStack(alignment: horizontalAlignment, spacing: 10) {
            PillView()
            if model.isExpanded {
                ExpandedPanelView()
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -10)),
                            removal: .scale(scale: 0.96, anchor: .top).combined(with: .opacity)))
            }
        }
        .padding(.horizontal, Theme.shadowInset)
        .padding(.top, 4)
        .padding(.bottom, Theme.shadowInset + 8)
    }

    private var horizontalAlignment: HorizontalAlignment {
        switch model.settings.pillPosition {
        case .topCenter: return .center
        case .topLeft: return .leading
        case .topRight: return .trailing
        }
    }

    private var alignment: Alignment {
        switch model.settings.pillPosition {
        case .topCenter: return .top
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        }
    }
}
#endif
