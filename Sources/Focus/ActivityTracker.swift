#if canImport(AppKit)
import AppKit
import CoreGraphics
import FocusCore

/// Samples the frontmost app (and, optionally, the active browser tab's domain) and user idle time.
@MainActor
final class ActivityTracker: NSObject {
    struct Sample {
        var key: UsageKey
        var appName: String
        var displayName: String { key.domain.map(DomainNames.displayName(for:)) ?? appName }
    }

    var browserTrackingEnabled = false
    private let probe = BrowserURLProbe()
    private var frontmost: NSRunningApplication?
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    override init() {
        super.init()
        frontmost = NSWorkspace.shared.frontmostApplication
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @objc private func appDidActivate(_ note: Notification) {
        frontmost = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            ?? NSWorkspace.shared.frontmostApplication
    }

    /// The app the user is in right now, or nil if it's Focus itself / unknown.
    func currentSample() -> Sample? {
        // Prefer the live value; the notification-cached one is a fallback.
        guard let app = NSWorkspace.shared.frontmostApplication ?? frontmost else { return nil }
        guard app.processIdentifier != ownPID, let bundleID = app.bundleIdentifier else { return nil }
        var domain: String?
        if browserTrackingEnabled, let browser = Browser(bundleID: bundleID) {
            domain = probe.domain(for: browser)
        }
        return Sample(key: UsageKey(bundleID: bundleID, domain: domain), appName: app.localizedName ?? bundleID)
    }

    /// Seconds since the last keyboard/mouse input.
    func idleSeconds() -> TimeInterval {
        let types: [CGEventType] = [.mouseMoved, .keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel, .flagsChanged]
        return types
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }

    var deniedBrowsers: [Browser] { probe.deniedBrowsers }

    func resetDeniedBrowsers() { probe.resetDenied() }

    func closeActiveTab(in browser: Browser) { probe.closeActiveTab(in: browser) }
}

/// Reads the active tab URL of supported browsers via AppleScript on a background queue,
/// so a slow browser or the one-time Automation permission prompt never blocks the UI.
final class BrowserURLProbe: @unchecked Sendable {
    private struct Cached {
        var domain: String?
        var fetchedAt: Date
    }

    private let queue = DispatchQueue(label: "com.colehollander.focus.browser-probe", qos: .utility)
    private let lock = NSLock()
    private var cache: [Browser: Cached] = [:]
    private var inFlight: Set<Browser> = []
    private var denied: Set<Browser> = []
    /// Compiled scripts; only touched on `queue`.
    private var scripts: [Browser: NSAppleScript] = [:]
    private let refreshInterval: TimeInterval = 1.0

    /// Latest known domain for this browser's front tab. Kicks off a refresh if stale;
    /// returns the cached value immediately (nil until the first answer arrives).
    func domain(for browser: Browser) -> String? {
        lock.lock()
        let cached = cache[browser]
        let isDenied = denied.contains(browser)
        let needsRefresh = !isDenied && !inFlight.contains(browser)
            && (cached == nil || Date().timeIntervalSince(cached!.fetchedAt) >= refreshInterval)
        if needsRefresh { inFlight.insert(browser) }
        lock.unlock()

        if needsRefresh {
            queue.async { [weak self] in self?.fetch(browser) }
        }
        return cached?.domain
    }

    var deniedBrowsers: [Browser] {
        lock.lock(); defer { lock.unlock() }
        return Browser.allCases.filter { denied.contains($0) }
    }

    func resetDenied() {
        lock.lock()
        denied.removeAll()
        lock.unlock()
    }

    /// Close the front tab, then refresh the cached domain so tracking sees the new tab right away.
    func closeActiveTab(in browser: Browser) {
        queue.async { [weak self] in
            var errorInfo: NSDictionary?
            NSAppleScript(source: browser.closeActiveTabScript)?.executeAndReturnError(&errorInfo)
            guard let self else { return }
            self.lock.lock()
            self.cache[browser] = nil
            self.inFlight.insert(browser)
            self.lock.unlock()
            self.fetch(browser)
        }
    }

    private func fetch(_ browser: Browser) {
        let script: NSAppleScript?
        if let existing = scripts[browser] {
            script = existing
        } else {
            script = NSAppleScript(source: browser.activeTabScript)
            scripts[browser] = script
        }
        var errorInfo: NSDictionary?
        let result = script?.executeAndReturnError(&errorInfo)

        var domain: String?
        var nowDenied = false
        if let errorInfo {
            let code = (errorInfo["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue ?? 0
            // -1743: user denied Automation permission. -1744: would require consent but prompting not allowed.
            nowDenied = code == -1743 || code == -1744
        } else if let url = result?.stringValue {
            domain = DomainNames.domain(fromURL: url)
        }

        lock.lock()
        inFlight.remove(browser)
        cache[browser] = Cached(domain: domain, fetchedAt: Date())
        if nowDenied { denied.insert(browser) }
        lock.unlock()
    }
}
#endif
