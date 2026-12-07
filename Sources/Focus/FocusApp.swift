#if canImport(AppKit)
import AppKit
import Combine
import FocusCore
import SwiftUI

@main
struct FocusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environmentObject(model)
        } label: {
            MenuBarLabel()
                .environmentObject(model)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var panelController: PanelController?
    private var hotKeyObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon even when launched outside the bundle (e.g. `swift run`).
        NSApp.setActivationPolicy(.accessory)

        let model = AppModel.shared
        model.bootstrap()

        let controller = PanelController(model: model)
        panelController = controller
        controller.show()

        HotKeyCenter.shared.onPress = { [weak self] in self?.panelController?.toggleFromHotKey() }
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
}

/// Menu bar title: timer while a session is going, an icon otherwise.
struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.engine.isFresh {
            Image(systemName: "timer")
        } else {
            // A single Text: MenuBarExtra labels sometimes drop all but the first view of an HStack.
            let icon = model.engine.phase == .focus ? "bolt.fill" : "cup.and.saucer.fill"
            Text("\(Image(systemName: icon)) \(TimeText.clock(model.remaining))")
                .monospacedDigit()
        }
    }
}

/// Backup controls in the menu bar.
struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let engine = model.engine
        Text("\(engine.phase.emoji) \(model.headerTitle)")
        Text("\(TimeText.clock(model.remaining)) · \(model.nextTransitionText)")
        Divider()
        if engine.isIdle {
            Button(model.startTitle) { model.startOrResume() }
                .keyboardShortcut("s")
        } else {
            Button(engine.isRunning ? "Pause" : "Resume") { model.togglePause() }
                .keyboardShortcut("p")
        }
        Button("Skip to \(engine.nextPhase.title)") { model.skip() }
        Button("Stop") { model.stop() }
            .disabled(engine.isFresh)
        Divider()
        Button(model.isExpanded ? "Hide Panel" : "Show Panel") { model.toggleExpanded() }
        Toggle("Show Floating Pill", isOn: Binding(
            get: { model.settings.showPill },
            set: { model.settings.showPill = $0 }))
        Button("Settings…") { SettingsWindowController.shared.show() }
            .keyboardShortcut(",")
        Divider()
        Button("Quit Focus") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
#else
// Focus is a macOS app; on other platforms only FocusCore builds (for tests).
@main
enum FocusUnsupportedPlatform {
    static func main() {
        print("Focus requires macOS. Run `swift test` to exercise FocusCore.")
    }
}
#endif
