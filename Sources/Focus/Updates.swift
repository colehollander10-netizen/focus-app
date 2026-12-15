#if canImport(AppKit)
import AppKit
import Sparkle
import SwiftUI

@MainActor
final class Updates: NSObject, SPUUpdaterDelegate {
    static let shared = Updates()
    private var controller: SPUStandardUpdaterController?
    private var pending: Task<Void, Never>?

    func start() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
    }

    var updater: SPUUpdater? { controller?.updater }

    private var canRestart: Bool {
        let model = AppModel.shared
        return model.engine.isFresh && !model.isExpanded && !model.presenting &&
            model.recap == nil && model.dayWrap == nil && model.reminder == nil &&
            NSApp.modalWindow == nil && !NSApp.windows.contains { $0.isVisible && $0.canBecomeMain }
    }

    private func waitForIdle(_ install: @escaping () -> Void) {
        pending?.cancel()
        pending = Task { @MainActor in
            while !self.canRestart {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self.pending = nil
            install()
        }
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        waitForIdle(install)
        return true
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock install: @escaping () -> Void) -> Bool {
        guard !canRestart else { return false }
        waitForIdle(install)
        return true
    }
}

struct UpdateSettings: View {
    let updater: SPUUpdater
    var body: some View {
        SettingsSection(title: "Updates") {
            ToggleRow(title: "Update Focus automatically",
                      detail: "Install verified releases when the timer resets and Focus windows are closed.",
                      isOn: Binding(get: { updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates },
                                    set: { enabled in
                                        updater.automaticallyChecksForUpdates = enabled
                                        updater.automaticallyDownloadsUpdates = enabled
                                    }))
            SettingsRow(title: "Version " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""), divider: false) {
                CapsuleButton(title: "Check for Updates…", height: 26) { updater.checkForUpdates() }
            }
        }
    }
}
#endif
