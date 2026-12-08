#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

@main
struct FocusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Everything lives in the menu bar item (see MenuBarController). The settings
        // window is managed by SettingsWindowController.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var hotKeyObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon even when launched outside the bundle (e.g. `swift run`).
        NSApp.setActivationPolicy(.accessory)

        let model = AppModel.shared
        model.bootstrap()
        menuBar = MenuBarController(model: model)

        HotKeyCenter.shared.onPress = { [weak self] in self?.menuBar?.togglePanelFromHotKey() }
        HotKeyCenter.shared.register(model.settings.hotKey)
        hotKeyObserver = model.$settings
            .map(\.hotKey)
            .removeDuplicates()
            .dropFirst()
            .sink { preset in HotKeyCenter.shared.register(preset) }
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
        case "extend":
            model.extendFiveMinutes()
        case "open":
            if let name = value("tab")?.lowercased(),
               let tab = PanelTab(rawValue: name) {
                model.selectedTab = tab
            }
            model.panelTakesFocus = false
            model.setExpanded(true)
        case "close":
            model.setExpanded(false)
        case "settings":
            SettingsWindowController.shared.show()
        default:
            break
        }
    }
}
#endif
