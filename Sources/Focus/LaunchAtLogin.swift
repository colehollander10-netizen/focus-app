#if canImport(AppKit)
import Foundation
import ServiceManagement

/// Launch at login via SMAppService (macOS 13+). Requires running from a .app bundle.
enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// True when make-app.sh installed its launch agent: Focus already opens at login through it.
    static var managedByInstaller: Bool {
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let agent = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(id).plist")
        return FileManager.default.fileExists(atPath: agent.path)
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
        } else {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
        }
    }
}
#endif
