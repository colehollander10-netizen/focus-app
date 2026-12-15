#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

/// Plain AppKit entry point. A SwiftUI `App` needs at least one scene, and its placeholder
/// `Settings` scene opened as an empty window at launch. Everything lives in the menu bar item
/// (see MenuBarController); SettingsWindowController owns the settings window.
@main
enum FocusMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.mainMenu = makeMainMenu()
        withExtendedLifetime(delegate) { app.run() }
    }

    /// No menu bar shows (accessory app), but the Edit menu's key equivalents make
    /// ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z work in text fields, and ⌘W closes Settings.
    @MainActor
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Focus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        return main
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var breakOverlay: BreakOverlayController?
    private var hotKeyObservers: [AnyCancellable] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon even when launched outside the bundle (e.g. `swift run`).
        NSApp.setActivationPolicy(.accessory)

        let model = AppModel.shared
        model.bootstrap()
        Updates.shared.start()
        menuBar = MenuBarController(model: model)
        breakOverlay = BreakOverlayController(model: model)

        let keys = HotKeyCenter.shared
        keys.onPress(.panel) { [weak self] in self?.menuBar?.togglePanelFromHotKey() }
        keys.onPress(.pill) { model.togglePillHidden() }
        keys.onPress(.pause) { model.toggleTimerFromKeyboard() }
        keys.onPress(.extend) { model.extendFocus() }
        keys.onPress(.takeBreak) { model.takeBreakNow() }
        keys.onPress(.restore) { model.restoreRound() }
        keys.onPress(.compact) { model.toggleCompactPill() }
        keys.onPress(.presentation) { model.manualPresentation.toggle() }
        hotKeyObservers = [
            model.$settings.map(HotKeyCenter.Slot.bindings).removeDuplicates()
                .sink { keys.apply($0) }
        ]
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.saveSnapshot()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppModel.shared.setExpanded(true)
        return false
    }

    /// `focus://start`, `focus://pause`, `focus://toggle`, `focus://stop`, `focus://skip`, `focus://extend`,
    /// `focus://open?tab=stats`, `focus://close`, for Raycast, Shortcuts or scripts.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { URLCommand.run(url, model: AppModel.shared) }
    }
}

enum URLCommand {
    @MainActor
    static func run(_ url: URL, model: AppModel) {
        guard url.scheme?.lowercased() == "focus" else { return }
        let command = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            guard let raw = query.first(where: { $0.name == name })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return raw
        }
        switch command {
        case "start":
            // focus://start?task=Write%20spec picks or creates that task, then starts.
            if let task = value("task"), !model.engine.isRunning {
                model.startRound(intention: task)
            } else if !model.engine.isRunning {
                model.startOrResume()
            }
        case "add":
            // focus://add?title=Reply%20to%20Sam adds to the backlog without touching the timer.
            if let title = value("title") { model.tasks.add(title) }
        case "pause":
            if model.engine.isRunning { model.togglePause() }
        case "toggle":
            model.togglePause()
        case "stop":
            model.stop()
        case "skip":
            model.skip()
        case "end-day", "endday":
            model.endDay()
        case "extend":
            model.extendFiveMinutes()
        case "open":
            if let name = value("tab")?.lowercased(),
               let tab = PanelTab(rawValue: name) {
                model.selectedTab = tab
            }
            model.panelTakesFocus = false
            model.setExpanded(true)
        case "pill":
            // focus://pill?action=toggle|hide|show|reset
            switch value("action")?.lowercased() ?? "toggle" {
            case "hide": model.settings.pillHidden = true
            case "show": model.settings.pillHidden = false
            case "reset": model.resetPillPosition()
            default: model.togglePillHidden()
            }
        case "close":
            model.setExpanded(false)
        case "copy-summary":
            // Puts an image of today's stats on the clipboard.
            DaySummaryImage.copyToday(from: model)
        case "join":
            // focus://join?code=k7qm-3xvd-9fhw-tz2p&server=https://… from a friend's invite.
            if let code = value("code") { model.joinFriends(code: code, server: value("server")) }
        case "settings":
            // focus://settings?pane=friends opens a specific page.
            SettingsWindowController.shared.show(pane: value("pane").flatMap { SettingsPage(rawValue: $0.lowercased()) })
        default:
            break
        }
    }
}
#endif
