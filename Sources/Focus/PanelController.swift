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
        model.$settings
            .map { [$0.pillHidden ? 1 : 0, $0.pillCenter?.x ?? -1, $0.pillCenter?.y ?? -1] }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.refreshStage() } }
            .store(in: &cancellables)
        model.onPillDrag = { [weak self] phase in self?.pillDrag(phase) }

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
        if pillMode { return pillStageFrame() }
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

    /// After the close animation: back to just the pill, or hide entirely in menu bar mode or when the pill is hidden.
    private func settleCollapsed() {
        guard dragStart == nil else { return }
        if pillMode && !model.settings.pillHidden {
            stage.setFrame(pillStageFrame(), display: true)
            stage.orderFrontRegardless()
        } else {
            stage.orderOut(nil)
        }
    }

    /// Re-place the stage after the pill moved, was hidden or shown, or the screens changed.
    private func refreshStage() {
        guard dragStart == nil else { return }
        if model.isExpanded {
            stage.setFrame(stageFrame(expanded: true), display: true)
        } else {
            settleCollapsed()
        }
    }

    // MARK: - Floating pill placement

    /// In pill mode the stage window keeps one size, open or closed. A resize re-lays out the content,
    /// and SwiftUI animates that as the pill sliding. The empty part of the window is transparent,
    /// so clicks there reach the app below.
    private func pillStageFrame() -> NSRect {
        let pill = pillRect()
        let layout = stageLayout(for: pill)
        if model.stageLayout != layout { model.stageLayout = layout }
        let size = stageSize(expanded: true)
        let x: CGFloat
        switch layout.edge {
        case .center: x = pill.midX - size.width / 2
        case .leading: x = pill.minX - Theme.shadowInset
        case .trailing: x = pill.maxX + Theme.shadowInset - size.width
        }
        let y = layout.panelAbove ? pill.minY - (Theme.shadowInset + 8) : pill.maxY + StageView.topPadding - size.height
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private var pillSize: CGSize {
        let size = NSHostingView(rootView: PillView().environmentObject(model)).fittingSize
        return CGSize(width: ceil(size.width), height: ceil(max(size.height, Theme.pillHeight)))
    }

    /// The pill's screen rect: the saved spot kept fully on a screen, or top center under the menu bar.
    private func pillRect() -> NSRect {
        let size = pillSize
        if let saved = model.settings.pillCenter {
            let center = NSPoint(x: saved.x, y: saved.y)
            let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
            // Anywhere below the menu bar, including over the Dock area; the pill floats above the Dock.
            let visible = screen?.visibleFrame ?? .zero
            let full = screen?.frame ?? .zero
            let x = min(max(center.x - size.width / 2, full.minX + 4), full.maxX - 4 - size.width)
            let y = min(max(center.y - size.height / 2, full.minY + 4), visible.maxY - StageView.topPadding - size.height)
            return NSRect(x: x, y: y, width: size.width, height: size.height)
        }
        let screen = NSScreen.screens.first ?? NSScreen.main
        let frame = screen?.frame ?? .zero
        let top = (screen?.visibleFrame.maxY ?? frame.maxY) - StageView.topPadding
        return NSRect(x: frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }

    /// Open the panel above a pill in the lower half of the screen, and keep it on screen near the sides.
    private func stageLayout(for pill: NSRect) -> StageLayout {
        let center = NSPoint(x: pill.midX, y: pill.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        let half = Theme.panelWidth / 2
        var layout = StageLayout()
        layout.panelAbove = pill.midY < visible.midY
        if pill.midX + half > visible.maxX { layout.edge = .trailing }
        else if pill.midX - half < visible.minX { layout.edge = .leading }
        return layout
    }

    private var dragStart: (mouse: NSPoint, origin: NSPoint, pill: NSRect)?

    /// Drag the pill: the window follows the mouse; on release the spot is saved and the panel side recomputed.
    private func pillDrag(_ phase: PillDragPhase) {
        guard pillMode else { return }
        let mouse = NSEvent.mouseLocation
        switch phase {
        case .changed:
            if dragStart == nil {
                let pill = pillRect()
                if model.isExpanded { model.setExpanded(false) }
                dragStart = (mouse, stage.frame.origin, pill)
            }
            guard let start = dragStart else { return }
            stage.setFrameOrigin(NSPoint(x: start.origin.x + mouse.x - start.mouse.x,
                                         y: start.origin.y + mouse.y - start.mouse.y))
        case .ended:
            guard let start = dragStart else { return }
            dragStart = nil
            let moved = start.pill.offsetBy(dx: mouse.x - start.mouse.x, dy: mouse.y - start.mouse.y)
            model.settings.pillCenter = PillPoint(x: Double(moved.midX), y: Double(moved.midY))
            refreshStage()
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
        pillMode ? pillRect() : statusItemRect
    }

    @objc private func screensChanged() {
        if stage.isVisible { refreshStage() }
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
        // A pill in the lower half gets its callouts above it, like its panel.
        let y = pillMode && model.stageLayout.panelAbove
            ? min(anchor.maxY, visible.maxY - h)
            : min(anchor.minY, visible.maxY) - h
        return NSRect(x: round(x), y: round(y), width: w, height: h)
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

/// Panel placement around the floating pill: below it (pill near the top) or above it (pill in the lower half),
/// and lined up with the pill's center, or with its leading or trailing edge when the pill is near a screen side.
struct StageLayout: Equatable {
    enum Edge { case leading, center, trailing }
    var panelAbove = false
    var edge: Edge = .center

    var alignment: Alignment {
        switch (edge, panelAbove) {
        case (.leading, false): return .topLeading
        case (.center, false): return .top
        case (.trailing, false): return .topTrailing
        case (.leading, true): return .bottomLeading
        case (.center, true): return .bottom
        case (.trailing, true): return .bottomTrailing
        }
    }

    var horizontal: HorizontalAlignment {
        switch edge {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

enum PillDragPhase { case changed, ended }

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
        let showPill = pillMode && !model.settings.pillHidden
        let open = expandedOverride ?? model.isExpanded
        let layout = pillMode ? model.stageLayout : StageLayout()
        GlassStack(spacing: 14) {
            VStack(alignment: layout.horizontal, spacing: 10) {
                if open && layout.panelAbove { panel(pillMode: pillMode, anchor: .bottom) }
                if showPill {
                    PillView().glassID("pill", in: glass)
                }
                if open && !layout.panelAbove { panel(pillMode: pillMode, anchor: .top) }
            }
        }
        .animation(open ? Theme.spring : .easeOut(duration: 0.2), value: open)
        .padding(.horizontal, Theme.shadowInset)
        .padding(.top, layout.panelAbove ? Theme.shadowInset : Self.topPadding)
        .padding(.bottom, Theme.shadowInset + 8)
        .fixedSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: layout.alignment)
        .environment(\.colorScheme, .dark)
    }

    private func panel(pillMode: Bool, anchor: UnitPoint) -> some View {
        ExpandedPanelView()
            .glassID("panel", in: glass)
            .glassTransition(materialize: !pillMode)
            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: anchor)))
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
