#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

/// Borderless, non-activating, always-on-top panel. Hosts the drop-down card and the distraction callout.
final class FloatingPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false // SwiftUI draws the shadows
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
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

/// Hosting view that lets clicks fall through to the status bar button underneath.
final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Owns the menu bar item, the "stage" window (floating pill and/or drop-down panel) and the distraction callout.
///
/// The stage window grows to its open size *before* the open animation and shrinks only *after* the close
/// animation, so it never resizes mid-animation (that resizing is what made clicks look glitchy).
@MainActor
final class MenuBarController: NSObject {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let stage = FloatingPanel()
    private let nudgePanel = FloatingPanel()
    private var nudgeSize = CGSize(width: 380, height: 120)
    private var cancellables = Set<AnyCancellable>()
    private var collapseTask: Task<Void, Never>?
    private var nudgeHideTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var clickMonitor: Any?

    private var pillMode: Bool { model.settings.displayMode == .floatingPill }

    init(model: AppModel) {
        self.model = model
        super.init()
        setUpStatusItem()
        setUpStage()
        setUpNudgePanel()

        model.$isExpanded
            .removeDuplicates()
            .sink { [weak self] expanded in self?.expandedChanged(expanded) }
            .store(in: &cancellables)

        model.$settings.map(\.displayMode)
            .removeDuplicates()
            .sink { [weak self] mode in
                // Defer a runloop so `model.settings` already holds the new mode.
                Task { @MainActor [weak self] in self?.displayModeChanged(mode) }
            }
            .store(in: &cancellables)

        // @Published emits before storing, so hop a runloop turn before reading the model.
        model.$engine.combineLatest(model.$tasks)
            .receive(on: DispatchQueue.main)
            .map { [weak model] _, _ in model?.hoverText ?? "Focus" }
            .removeDuplicates()
            .sink { [weak self] text in self?.statusItem.button?.toolTip = text }
            .store(in: &cancellables)

        Publishers.CombineLatest3(model.$nudgeStage, model.$recap, model.$dayWrap)
            .map { stage, recap, wrap in stage >= .callout || recap != nil || wrap != nil }
            .removeDuplicates()
            .sink { [weak self] show in self?.nudgeChanged(show) }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        installMonitors()
    }

    // MARK: - Status item

    private func setUpStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("Focus")

        let label = MenuBarLabelView(onSizeChange: { [weak self] size in
            self?.statusItem.length = ceil(size.width)
        })
        .environmentObject(model)
        let host = PassthroughHostingView(rootView: label)
        host.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(host)
        NSLayoutConstraint.activate([
            host.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            host.centerYAnchor.constraint(equalTo: button.centerYAnchor),
        ])
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showContextMenu()
        } else {
            model.toggleExpanded()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let engine = model.engine
        menu.addItem(withTitle: model.headerTitle, action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        if engine.isIdle {
            menu.addItem(item(model.startTitle) { $0.startOrResume() })
        } else {
            menu.addItem(item(engine.isRunning ? "Pause" : "Resume") { $0.togglePause() })
        }
        menu.addItem(item("Skip to \(engine.nextPhase.title)") { $0.skip() })
        let stop = item("Stop") { $0.stop() }
        stop.isEnabled = !engine.isFresh
        menu.addItem(stop)
        let endDay = item("End Day") { $0.endDay() }
        endDay.isEnabled = model.canEndDay
        menu.addItem(endDay)
        menu.addItem(.separator())
        menu.addItem(item("Settings…") { _ in SettingsWindowController.shared.show() })
        menu.addItem(.separator())
        menu.addItem(item("Quit Focus") { _ in NSApp.terminate(nil) })
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func item(_ title: String, _ action: @escaping (AppModel) -> Void) -> NSMenuItem {
        ClosureMenuItem(title: title) { [weak self] in
            guard let self else { return }
            action(self.model)
        }
    }

    // MARK: - Stage (pill + panel)

    private func setUpStage() {
        stage.level = .statusBar
        let host = FirstMouseHostingView(rootView: AnyView(StageView().environmentObject(model)))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        stage.contentView = host
    }

    func togglePanelFromHotKey() {
        model.panelTakesFocus = true
        model.toggleExpanded()
    }

    /// Natural size of the stage when open or closed, measured off screen.
    private func stageSize(expanded: Bool) -> CGSize {
        let probe = NSHostingView(rootView: StageView(expandedOverride: expanded).environmentObject(model))
        let size = probe.fittingSize
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }

    /// Pill mode: hangs from the top center of the screen. Menu bar mode: hangs from the menu bar item.
    private func stageFrame(expanded: Bool) -> NSRect {
        let size = stageSize(expanded: expanded)
        let screen = NSScreen.screens.first ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let midX: CGFloat
        let top: CGFloat
        if pillMode {
            midX = screen?.frame.midX ?? 0
            top = visible.maxY
        } else {
            let anchor = statusItemRect
            midX = anchor.midX
            top = min(anchor.minY, visible.maxY)
        }
        var x = midX - size.width / 2
        x = min(max(x, visible.minX), visible.maxX - size.width)
        return NSRect(x: round(x), y: round(top - size.height), width: size.width, height: size.height)
    }

    private func expandedChanged(_ expanded: Bool) {
        statusItem.button?.highlight(expanded)
        collapseTask?.cancel()
        if expanded {
            // Grow first, then let SwiftUI animate the panel into the space.
            stage.setFrame(stageFrame(expanded: true), display: true)
            stage.orderFrontRegardless()
            // Opened by click or hotkey: take keyboard focus so Space / Esc work immediately.
            if model.panelTakesFocus { stage.makeKey() }
            model.panelTakesFocus = true
        } else {
            if stage.isKeyWindow { stage.makeFirstResponder(nil) }
            collapseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self, !Task.isCancelled, !self.model.isExpanded else { return }
                self.settleCollapsed()
            }
        }
    }

    /// After the close animation: shrink to just the pill, or hide entirely in menu bar mode.
    private func settleCollapsed() {
        if pillMode {
            stage.setFrame(stageFrame(expanded: false), display: true)
            stage.orderFrontRegardless()
        } else {
            stage.orderOut(nil)
        }
    }

    /// Menu bar item or floating pill, never both.
    private func displayModeChanged(_ mode: DisplayMode) {
        statusItem.isVisible = mode == .menuBar
        if model.isExpanded {
            stage.setFrame(stageFrame(expanded: true), display: true)
        } else {
            settleCollapsed()
        }
    }

    /// Screen rect of the menu bar item, or a top-center fallback if it's hidden (e.g. by a menu bar manager).
    private var statusItemRect: NSRect {
        if statusItem.isVisible, let window = statusItem.button?.window, window.frame.width > 0, window.screen != nil {
            return window.frame
        }
        let screen = NSScreen.screens.first ?? NSScreen.main
        let frame = screen?.frame ?? .zero
        let top = screen?.visibleFrame.maxY ?? frame.maxY
        return NSRect(x: frame.midX - 1, y: top, width: 2, height: 0)
    }

    /// Where callouts hang from: under the pill in pill mode, under the menu bar item otherwise.
    private var calloutAnchor: NSRect {
        guard pillMode else { return statusItemRect }
        let screen = NSScreen.screens.first ?? NSScreen.main
        let top = (screen?.visibleFrame.maxY ?? 0) - StageView.topPadding
        return NSRect(x: (screen?.frame.midX ?? 0) - 1, y: top - Theme.pillHeight, width: 2, height: Theme.pillHeight)
    }

    @objc private func screensChanged() {
        if stage.isVisible { stage.setFrame(stageFrame(expanded: model.isExpanded), display: true) }
        if nudgePanel.isVisible { nudgePanel.setFrame(calloutFrame(for: nudgeSize), display: true) }
    }

    // MARK: - Distraction callout and round recap

    private func setUpNudgePanel() {
        nudgePanel.level = .statusBar
        let root = NudgeRootView(onSizeChange: { [weak self] size in
            guard let self, size.width > 1, size.height > 1 else { return }
            self.nudgeSize = size
            self.nudgePanel.setFrame(self.calloutFrame(for: size), display: true)
        })
        .environmentObject(model)
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        nudgePanel.contentView = host
    }

    private func calloutFrame(for size: CGSize) -> NSRect {
        let anchor = calloutAnchor
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor.insetBy(dx: -2, dy: -2)) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let w = ceil(size.width), h = ceil(size.height)
        let x = min(max(anchor.midX - w / 2, visible.minX), visible.maxX - w)
        return NSRect(x: round(x), y: round(min(anchor.minY, visible.maxY) - h), width: w, height: h)
    }

    private func nudgeChanged(_ show: Bool) {
        if show {
            nudgeHideTask?.cancel()
            nudgePanel.setFrame(calloutFrame(for: nudgeSize), display: true)
            nudgePanel.orderFrontRegardless()
        } else {
            nudgeHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self, !Task.isCancelled, self.model.nudgeStage < .callout,
                      self.model.recap == nil, self.model.dayWrap == nil else { return }
                self.nudgePanel.orderOut(nil)
            }
        }
    }

    // MARK: - Keyboard and clicks

    private func installMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                return self.handleKey(event) == nil
            }
            return swallow ? nil : event
        }
        // Clicking anywhere outside Focus closes the panel, like a menu.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.isExpanded else { return }
                // macOS can report a click on our own menu bar item as outside. That click already toggles
                // the panel on mouse-up; closing here too would reopen it, so the panel would never close.
                if !self.pillMode, self.statusItemRect.contains(NSEvent.mouseLocation) { return }
                self.model.setExpanded(false)
            }
        }
    }

    /// Space toggles pause, Esc closes (or ends text editing first), 1–4 switch tabs, ⌘, opens Settings.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === stage, model.isExpanded else { return event }
        let editingText = stage.firstResponder is NSText
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // Esc
            // In the Tasks tab Esc first ends a rename; elsewhere the only field is
            // "What are you working on?", which auto-focuses, so Esc closes straight away.
            if editingText && model.selectedTab == .tasks {
                stage.makeFirstResponder(nil)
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
            if !editingText, flags.isEmpty, let digit = event.charactersIgnoringModifiers.flatMap(Int.init),
               (1...PanelTab.allCases.count).contains(digit) {
                model.selectedTab = PanelTab.allCases[digit - 1]
                return nil
            }
            return event
        }
    }
}

/// NSMenuItem that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}

/// The pill (in pill mode) and the panel, in one Liquid Glass container: in pill mode the panel grows out of
/// the pill as one piece of glass; in menu bar mode it materializes under the menu bar item.
struct StageView: View {
    @EnvironmentObject var model: AppModel
    /// Set when measuring the open/closed size off screen.
    var expandedOverride: Bool? = nil
    @Namespace private var glass

    static let topPadding: CGFloat = 6

    var body: some View {
        let pillMode = model.settings.displayMode == .floatingPill
        let open = expandedOverride ?? model.isExpanded
        GlassStack(spacing: 14) {
            VStack(spacing: 10) {
                if pillMode {
                    PillView().glassID("pill", in: glass)
                }
                if open {
                    ExpandedPanelView()
                        .glassID("panel", in: glass)
                        .glassTransition(materialize: !pillMode)
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
        }
        .animation(open ? Theme.spring : .easeOut(duration: 0.2), value: open)
        .padding(.horizontal, Theme.shadowInset)
        .padding(.top, Self.topPadding)
        .padding(.bottom, Theme.shadowInset + 8)
        .fixedSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
}

/// GlassEffectContainer on macOS 26+, so nearby glass shapes render and morph together.
struct GlassStack<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

extension View {
    @ViewBuilder
    func glassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(macOS 26.0, *) { glassEffectID(id, in: namespace) } else { self }
    }

    @ViewBuilder
    func glassTransition(materialize: Bool) -> some View {
        if #available(macOS 26.0, *) {
            glassEffectTransition(materialize ? .materialize : .matchedGeometry)
        } else {
            self
        }
    }
}
#endif
