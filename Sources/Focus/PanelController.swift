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
    private let stageHost = FirstMouseHostingView(rootView: AnyView(EmptyView()))
    private let nudgePanel = FloatingPanel()
    private var nudgeSize = CGSize(width: 380, height: 120)
    private var cancellables = Set<AnyCancellable>()
    private var collapseTask: Task<Void, Never>?
    private var nudgeHideTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var clickMonitor: Any?

    private var passThrough = false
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

        model.$now
            .receive(on: DispatchQueue.main)
            .map { [weak model] _ in model?.showLastMinute ?? false }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                if self?.pillMode == true { self?.refreshStage() }
            }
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
            .sink { [weak self] text in self?.statusItem.button?.toolTip = self?.model.presenting == true ? "Presentation Mode" : text }
            .store(in: &cancellables)

        Publishers.CombineLatest4(model.$nudgeStage, model.$recap, model.$dayWrap, model.$reminder)
            .map { stage, recap, wrap, reminder in stage >= .callout || recap != nil || wrap != nil || reminder != nil }
            .combineLatest(model.$isExpanded, model.$presenting)
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] show, expanded, presenting in
                guard let self else { return }
                // Both windows use the same space. Restore a pending card when the panel closes.
                if expanded || presenting {
                    self.nudgeHideTask?.cancel()
                    self.nudgePanel.orderOut(nil)
                } else {
                    self.nudgeChanged(show)
                }
            }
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

        model.$presenting.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] active in
                guard let self else { return }
                self.statusItem.isVisible = active || !self.pillMode
                if active {
                    self.stage.orderOut(nil)
                    self.nudgePanel.orderOut(nil)
                    self.statusItem.button?.toolTip = "Presentation Mode"
                } else {
                    self.statusItem.button?.toolTip = model.hoverText
                    self.refreshStage()
                }
            }.store(in: &cancellables)
        model.$pillHovered.combineLatest(model.$settings.map(\.comfort.compact).removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self, self.pillMode else { return }
                self.refreshStage()
            }.store(in: &cancellables)
        Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.checkOption() }.store(in: &cancellables)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.checkSharing() }.store(in: &cancellables)
        checkSharing()
        installMonitors()
    }

    private func checkOption() {
        let through = pillMode && !model.isExpanded && model.settings.comfort.passThrough
            && NSEvent.modifierFlags.contains(.option) && dragStart == nil
        guard through != passThrough else { return }
        passThrough = through
        stage.ignoresMouseEvents = through
        if through { model.pillHovered = false }
        stage.alphaValue = through ? 0.12 : 1
    }

    private func checkSharing() {
        model.sharingDetected = stage.hasActiveWindowSharingSession || nudgePanel.hasActiveWindowSharingSession
            || NSScreen.screens.contains { CGDisplayIsInMirrorSet($0.focusDisplayID) != 0 }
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
        if model.presenting {
            let menu = NSMenu()
            if model.manualPresentation {
                menu.addItem(item("End Presentation Mode") { $0.manualPresentation = false })
            } else {
                menu.addItem(item("Show Focus while sharing") { $0.settings.comfort.hideWhileSharing = false })
            }
            menu.addItem(item("Settings…") { _ in SettingsWindowController.shared.show() })
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
            return
        }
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
        if engine.phase == .focus && !engine.isIdle {
            menu.addItem(item("Add 5 Minutes") { $0.extendFiveMinutes() })
            menu.addItem(item("Break Now") { $0.takeBreakNow() })
        } else {
            menu.addItem(item("Skip to \(engine.nextPhase.title)") { $0.skip() })
        }
        let stop = item("Stop") { $0.stop() }
        stop.isEnabled = !engine.isFresh
        menu.addItem(stop)
        let endDay = item("End Day") { $0.endDay() }
        endDay.isEnabled = model.canEndDay
        menu.addItem(endDay)
        menu.addItem(.separator())
        menu.addItem(item("Presentation Mode") { $0.manualPresentation = true })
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
        stageHost.rootView = AnyView(StageView(onPillResize: { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.refreshStage() }
        }).environmentObject(model))
        stageHost.sizingOptions = []
        let viewport = NSView(frame: stage.contentView!.bounds)
        viewport.clipsToBounds = true
        viewport.addSubview(stageHost)
        stage.contentView = viewport
    }

    /// Keep the SwiftUI layout stable. Only the visible part should own screen space
    /// because even transparent parts of a glass window can intercept other apps' clicks.
    private func placeStage(expanded: Bool) {
        let pill = pillMode ? pillRect() : nil
        let full = pill.map(pillStageFrame(for:)) ?? menuStageFrame()
        let frame = expanded ? full : (pill ?? full)
        stage.setFrame(frame, display: false)
        stageHost.frame = full.offsetBy(dx: -frame.minX, dy: -frame.minY)
        stage.displayIfNeeded()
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

    private func menuStageFrame() -> NSRect {
        let size = stageSize(expanded: true)
        let visible = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame ?? .zero
        let anchor = statusItemRect
        let midX = anchor.midX
        let top = min(anchor.minY, visible.maxY)
        var x = midX - size.width / 2
        x = min(max(x, visible.minX), visible.maxX - size.width)
        return NSRect(x: round(x), y: round(top - size.height), width: size.width, height: size.height)
    }

    private func expandedChanged(_ expanded: Bool) {
        guard !model.presenting else { stage.orderOut(nil); return }
        statusItem.button?.highlight(expanded)
        collapseTask?.cancel()
        if expanded {
            // Grow first, then let SwiftUI animate the panel into the space.
            placeStage(expanded: true)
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
        if pillMode && !model.settings.pillHidden && !model.presenting {
            placeStage(expanded: false)
            stage.orderFrontRegardless()
        } else {
            stage.orderOut(nil)
        }
    }

    /// Re-place the stage after the pill moved, was hidden or shown, or the screens changed.
    private func refreshStage() {
        guard dragStart == nil else { return }
        if model.isExpanded {
            placeStage(expanded: true)
        } else {
            settleCollapsed()
        }
        if nudgePanel.isVisible {
            nudgePanel.setFrame(calloutFrame(for: nudgeSize), display: true)
        }
    }

    // MARK: - Floating pill placement

    private func pillStageFrame(for pill: NSRect) -> NSRect {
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
        let prefs = model.settings.comfort
        if let preferred = prefs.preferredDisplay {
            let display = NSScreen.screens.first { $0.focusKey == preferred } ?? NSScreen.screens.first
            if let screen = display {
                let bounds = screen.frame
                let point = prefs.displayPositions[screen.focusKey] ?? PillPoint(x: 0.5, y: 1)
                let x = bounds.minX + bounds.width * point.x - size.width / 2
                let y = bounds.minY + bounds.height * point.y - size.height / 2
                return NSRect(x: min(max(x, bounds.minX + 4), bounds.maxX - 4 - size.width),
                              y: min(max(y, bounds.minY + 4), screen.visibleFrame.maxY - StageView.topPadding - size.height),
                              width: size.width, height: size.height)
            }
        }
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
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
            let bounds = screen.frame
            let visible = screen.visibleFrame
            func snapped(_ value: CGFloat, _ guides: [CGFloat]) -> CGFloat {
                guard model.settings.comfort.snap else { return value }
                return guides.first { abs(value - $0) <= 16 } ?? value
            }
            let x = snapped(moved.midX, [bounds.midX, bounds.minX + moved.width/2 + 6, bounds.maxX - moved.width/2 - 6])
            let y = snapped(moved.midY, [visible.midY, visible.minY + moved.height/2 + 6, visible.maxY - moved.height/2 - 6])
            var settings = model.settings
            if settings.comfort.preferredDisplay == nil,
               let previous = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: start.pill.midX, y: start.pill.midY)) }) {
                settings.comfort.displayPositions[previous.focusKey] = PillPoint(
                    x: (start.pill.midX - previous.frame.minX) / previous.frame.width,
                    y: (start.pill.midY - previous.frame.minY) / previous.frame.height)
            }
            settings.comfort.displayPositions[screen.focusKey] = PillPoint(
                x: (x - bounds.minX) / bounds.width, y: (y - bounds.minY) / bounds.height)
            settings.comfort.preferredDisplay = screen.focusKey
            settings.pillCenter = PillPoint(x: x, y: y)
            model.settings = settings
            refreshStage()
        }
    }

    /// Menu bar item or floating pill, never both.
    private func displayModeChanged(_ mode: DisplayMode) {
        statusItem.isVisible = model.presenting || mode == .menuBar
        if model.isExpanded {
            placeStage(expanded: true)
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
        checkSharing()
        if stage.isVisible { refreshStage() }
        if nudgePanel.isVisible { nudgePanel.setFrame(calloutFrame(for: nudgeSize), display: true) }
    }

    // MARK: - Distraction callout and round recap

    private func setUpNudgePanel() {
        // The pill window comes forward again as it collapses. Keep pending cards clickable above it.
        nudgePanel.level = NSWindow.Level(rawValue: stage.level.rawValue + 1)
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
        if show && !model.presenting {
            nudgeHideTask?.cancel()
            nudgePanel.setFrame(calloutFrame(for: nudgeSize), display: true)
            nudgePanel.orderFrontRegardless()
        } else {
            nudgeHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard let self, !Task.isCancelled, self.model.nudgeStage < .callout,
                      self.model.recap == nil, self.model.dayWrap == nil, self.model.reminder == nil else { return }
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

    /// Only the panel owns these commands. Leave unmodified typing and text-editing commands alone.
    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === stage, model.isExpanded, NSApp.modalWindow == nil else { return event }
        let editing = stage.firstResponder is NSText
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags.isEmpty && event.keyCode == 53 {
            if editing && model.selectedTab == .tasks { stage.makeFirstResponder(nil) }
            else { model.setExpanded(false) }
            return nil
        }
        if flags.isEmpty && editing { return event }
        if (flags.isEmpty || flags == .command), let number = Int(key),
           (1...PanelTab.allCases.count).contains(number) {
            model.selectedTab = PanelTab.allCases[number - 1]
            return nil
        }
        if flags.isEmpty && event.keyCode == 49 {
            if !event.isARepeat { model.toggleTimerFromKeyboard() }
            return nil
        }
        if (flags == [.command, .shift] && key == "+") || (flags == .command && (key == "=" || key == "+")) {
            if !event.isARepeat { model.extendFocus() }
            return nil
        }
        guard flags == .command else { return event }
        if event.keyCode == 36 || event.keyCode == 76 {
            if !event.isARepeat { model.toggleTimerFromKeyboard() }
            return nil
        }
        switch key {
        case "k" where model.settings.displayMode == .floatingPill:
            if !event.isARepeat { model.toggleCompactPill() }
        case "b": if !event.isARepeat { model.takeBreakNow() }
        case "r": if !event.isARepeat { model.restoreRound() }
        case "t": if !event.isARepeat { model.editTime() }
        case "n":
            model.selectedTab = .tasks
            model.focusNewTask = true
        case ",": SettingsWindowController.shared.show()
        case "5": SettingsWindowController.shared.show(pane: .history)
        case "/": SettingsWindowController.shared.show(pane: .shortcuts)
        default: return event
        }
        return nil
    }
}

private extension NSScreen {
    var focusDisplayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    var focusKey: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(focusDisplayID)?.takeRetainedValue() else {
            return String(focusDisplayID)
        }
        return CFUUIDCreateString(nil, uuid) as String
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
    var onPillResize: (() -> Void)?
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
                        .onGeometryChange(for: CGSize.self, of: { $0.size }) { _ in
                            onPillResize?()
                        }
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
