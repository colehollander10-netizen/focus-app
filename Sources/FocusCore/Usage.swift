import Foundation

/// Identifies "where the user was": an app, optionally narrowed to a website domain for browsers.
public struct UsageKey: Hashable, Codable, Sendable {
    public var bundleID: String
    public var domain: String?

    public init(bundleID: String, domain: String? = nil) {
        self.bundleID = bundleID
        self.domain = domain.map(DomainNames.normalize)
    }

    public var id: String { domain.map { "\(bundleID)|\($0)" } ?? bundleID }
}

/// Accumulated time for one key.
public struct UsageEntry: Codable, Hashable, Sendable, Identifiable {
    public var key: UsageKey
    /// Localized app name captured at sample time (so history renders without the app installed).
    public var appName: String
    public var seconds: TimeInterval

    public init(key: UsageKey, appName: String, seconds: TimeInterval) {
        self.key = key
        self.appName = appName
        self.seconds = seconds
    }

    public var id: String { key.id }

    /// Name to show in lists: the site's friendly name for browser tabs, else the app name.
    public var displayName: String {
        if let domain = key.domain { return DomainNames.displayName(for: domain) }
        return appName
    }
}

/// Per-key time totals.
public struct UsageLedger: Codable, Equatable, Sendable {
    public private(set) var entries: [String: UsageEntry] = [:]

    public init() {}

    public init(entries: [UsageEntry]) {
        for e in entries { add(e.key, appName: e.appName, seconds: e.seconds) }
    }

    public mutating func add(_ key: UsageKey, appName: String, seconds: TimeInterval) {
        guard seconds > 0, seconds.isFinite else { return }
        if var existing = entries[key.id] {
            existing.seconds += seconds
            if !appName.isEmpty { existing.appName = appName }
            entries[key.id] = existing
        } else {
            entries[key.id] = UsageEntry(key: key, appName: appName, seconds: seconds)
        }
    }

    public mutating func merge(_ other: UsageLedger) {
        for e in other.entries.values { add(e.key, appName: e.appName, seconds: e.seconds) }
    }

    public mutating func removeAll() { entries.removeAll() }

    public var isEmpty: Bool { entries.isEmpty }

    public var total: TimeInterval { entries.values.reduce(0) { $0 + $1.seconds } }

    /// Entries ordered by time spent, largest first (ties broken by name for stable UI).
    public var sorted: [UsageEntry] {
        entries.values.sorted { a, b in
            a.seconds != b.seconds ? a.seconds > b.seconds : a.displayName < b.displayName
        }
    }
}

/// Converts periodic samples into elapsed-time increments, capping gaps so that time spent
/// asleep (or a stalled main thread) is not attributed to whichever app happened to be frontmost.
public struct UsageSampler: Sendable {
    public var maxGap: TimeInterval
    public private(set) var lastSample: Date?

    public init(maxGap: TimeInterval = 5) {
        self.maxGap = maxGap
    }

    /// Seconds since the previous sample (0 for the first), clamped to `0...maxGap`.
    public mutating func sample(at now: Date) -> TimeInterval {
        defer { lastSample = now }
        guard let last = lastSample else { return 0 }
        return min(max(0, now.timeIntervalSince(last)), maxGap)
    }

    public mutating func reset() { lastSample = nil }
}
