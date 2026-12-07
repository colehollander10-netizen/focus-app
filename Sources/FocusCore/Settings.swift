import Foundation

public enum PillPosition: String, Codable, Sendable, CaseIterable, Identifiable {
    case topCenter, topLeft, topRight
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .topCenter: return "Top Center"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        }
    }
}

/// Global hotkey choices (a fixed list keeps the Carbon wrapper simple and conflict-free).
public enum HotKeyPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, commandShiftF, controlOptionF, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .controlOptionSpace: return "⌃⌥ Space"
        case .commandShiftF: return "⇧⌘ F"
        case .controlOptionF: return "⌃⌥ F"
        case .none: return "None"
        }
    }
}

public enum SoundChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case glass = "Glass", tink = "Tink", purr = "Purr", hero = "Hero", ping = "Ping", pop = "Pop", submarine = "Submarine"
    public var id: String { rawValue }
}

/// Everything the user can configure. Decoding tolerates missing keys so new settings never wipe old files.
public struct AppSettings: Codable, Equatable, Sendable {
    public var timer: TimerConfig = .default
    public var soundsEnabled = true
    public var focusEndSound: SoundChoice = .glass
    public var breakEndSound: SoundChoice = .purr
    public var notificationsEnabled = true
    public var hotKey: HotKeyPreset = .optionSpace
    public var pillPosition: PillPosition = .topCenter
    public var showPill = true
    public var trackApps = true
    public var trackBrowserDomains = false
    public var distractionThreshold: TimeInterval = 20
    public var nudgeOnDistraction = true
    public var idleThreshold: TimeInterval = 120
    public var rules: [CategoryRule] = CategoryRule.defaults

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case timer, soundsEnabled, focusEndSound, breakEndSound, notificationsEnabled, hotKey, pillPosition, showPill
        case trackApps, trackBrowserDomains, distractionThreshold, nudgeOnDistraction, idleThreshold, rules
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        timer = (try? c.decodeIfPresent(TimerConfig.self, forKey: .timer)) ?? d.timer
        soundsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .soundsEnabled)) ?? d.soundsEnabled
        focusEndSound = (try? c.decodeIfPresent(SoundChoice.self, forKey: .focusEndSound)) ?? d.focusEndSound
        breakEndSound = (try? c.decodeIfPresent(SoundChoice.self, forKey: .breakEndSound)) ?? d.breakEndSound
        notificationsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? d.notificationsEnabled
        hotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .hotKey)) ?? d.hotKey
        pillPosition = (try? c.decodeIfPresent(PillPosition.self, forKey: .pillPosition)) ?? d.pillPosition
        showPill = (try? c.decodeIfPresent(Bool.self, forKey: .showPill)) ?? d.showPill
        trackApps = (try? c.decodeIfPresent(Bool.self, forKey: .trackApps)) ?? d.trackApps
        trackBrowserDomains = (try? c.decodeIfPresent(Bool.self, forKey: .trackBrowserDomains)) ?? d.trackBrowserDomains
        distractionThreshold = (try? c.decodeIfPresent(TimeInterval.self, forKey: .distractionThreshold)) ?? d.distractionThreshold
        nudgeOnDistraction = (try? c.decodeIfPresent(Bool.self, forKey: .nudgeOnDistraction)) ?? d.nudgeOnDistraction
        idleThreshold = (try? c.decodeIfPresent(TimeInterval.self, forKey: .idleThreshold)) ?? d.idleThreshold
        rules = (try? c.decodeIfPresent([CategoryRule].self, forKey: .rules)) ?? d.rules
    }

    public var categorizer: Categorizer { Categorizer(rules: rules) }

    /// Insert or replace the rule for the same kind+pattern.
    public mutating func setRule(_ rule: CategoryRule) {
        if let i = rules.firstIndex(where: { $0.kind == rule.kind && $0.pattern.lowercased() == rule.pattern.lowercased() }) {
            rules[i].category = rule.category
            rules[i].displayName = rule.displayName
        } else {
            rules.append(rule)
        }
    }
}

/// In-flight state persisted so a relaunch (or crash) resumes the running timer.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    public var engine: TimerEngine
    /// Usage for the current focus round (not yet in history).
    public var roundUsage: UsageLedger
    /// Usage across the whole session (since Start, across rounds).
    public var sessionUsage: UsageLedger
    public var sessionStartedAt: Date?
    public var roundAwaySeconds: TimeInterval
    public var savedAt: Date

    public init(engine: TimerEngine, roundUsage: UsageLedger, sessionUsage: UsageLedger, sessionStartedAt: Date?, roundAwaySeconds: TimeInterval, savedAt: Date) {
        self.engine = engine
        self.roundUsage = roundUsage
        self.sessionUsage = sessionUsage
        self.sessionStartedAt = sessionStartedAt
        self.roundAwaySeconds = roundAwaySeconds
        self.savedAt = savedAt
    }
}
