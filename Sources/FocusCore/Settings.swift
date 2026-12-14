import Foundation

/// Where Focus lives: in the menu bar, or as a floating glass pill at the top of the screen. Never both.
public enum DisplayMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case menuBar, floatingPill
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .menuBar: return "Menu bar"
        case .floatingPill: return "Floating pill"
        }
    }
}

public enum HotKeyPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, commandShiftF, controlOptionF, controlOptionH, controlOptionP, controlOptionB, controlOption5, controlOptionR, controlOptionM, controlOptionK, none
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .optionSpace: return "⌥ Space"
        case .controlOptionSpace: return "⌃⌥ Space"
        case .commandShiftF: return "⇧⌘ F"
        case .controlOptionF: return "⌃⌥ F"
        case .controlOptionH: return "⌃⌥ H"
        case .controlOptionP: return "⌃⌥ P"
        case .controlOptionB: return "⌃⌥ B"
        case .controlOption5: return "⌃⌥ 5"
        case .controlOptionR: return "⌃⌥ R"
        case .controlOptionK: return "⌃⌥ K"
        case .controlOptionM: return "⌃⌥ M"
        case .none: return "None"
        }
    }
}

/// Where the floating pill sits: its center in global screen coordinates (AppKit, bottom-left origin).
public struct PillPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public enum SoundChoice: String, Codable, Sendable, CaseIterable, Identifiable {
    case glass = "Glass", tink = "Tink", purr = "Purr", hero = "Hero", ping = "Ping", pop = "Pop", submarine = "Submarine"
    public var id: String { rawValue }
}

/// Everything the user can configure. Decoding tolerates missing keys so new settings never wipe old files.
public struct AppSettings: Codable, Equatable, Sendable {
    public var timer: TimerConfig = .default
    public var comfort = ComfortSettings()
    public var soundsEnabled = true
    public var focusEndSound: SoundChoice = .glass
    public var breakEndSound: SoundChoice = .purr
    public var notificationsEnabled = true
    public var hotKey: HotKeyPreset = .optionSpace
    public var displayMode: DisplayMode = .floatingPill
    /// Global shortcut that hides or shows the floating pill.
    public var pillHotKey: HotKeyPreset = .controlOptionH
    public var pauseHotKey: HotKeyPreset = .none
    public var extendHotKey: HotKeyPreset = .none
    public var breakHotKey: HotKeyPreset = .none
    public var restoreHotKey: HotKeyPreset = .none
    public var compactHotKey: HotKeyPreset = .none
    public var presentHotKey: HotKeyPreset = .none
    public var pillHidden = false
    /// nil: the default spot, top center under the menu bar.
    public var pillCenter: PillPoint?
    public var trackApps = true
    public var trackBrowserDomains = true
    /// Seconds on a distracting app or site before Focus calls it out.
    public var distractionThreshold: TimeInterval = 15
    /// Show the callout under the menu bar when distracted (otherwise only the menu bar item changes).
    public var nudgeOnDistraction = true
    /// Close the distracting tab (or hide the distracting app) automatically if the callout is ignored.
    public var strictMode = false
    /// Cover every screen with a break countdown while a break runs.
    public var fullscreenBreaks = true
    public var breakSuggestions = true
    public var eyeRests = false
    public var lastMinuteReminder = true
    public var calendarSuggestions = false
    public var idleThreshold: TimeInterval = 120
    public var rules: [CategoryRule] = CategoryRule.defaults
    /// Which built-in rule list `rules` already includes (0 for settings saved before versioning).
    public var defaultRulesVersion = CategoryRule.defaultsVersion
    public var friends = FriendsSettings()

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case comfort, timer, soundsEnabled, focusEndSound, breakEndSound, notificationsEnabled, hotKey, displayMode
        case breakSuggestions, eyeRests, lastMinuteReminder, calendarSuggestions
        case pauseHotKey, extendHotKey, breakHotKey, restoreHotKey, presentHotKey, compactHotKey
        case pillHotKey, pillHidden, pillCenter
        case trackApps, trackBrowserDomains, distractionThreshold, nudgeOnDistraction, strictMode, fullscreenBreaks, idleThreshold, rules, defaultRulesVersion, friends
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        comfort = (try? c.decodeIfPresent(ComfortSettings.self, forKey: .comfort)) ?? d.comfort
        timer = (try? c.decodeIfPresent(TimerConfig.self, forKey: .timer)) ?? d.timer
        soundsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .soundsEnabled)) ?? d.soundsEnabled
        focusEndSound = (try? c.decodeIfPresent(SoundChoice.self, forKey: .focusEndSound)) ?? d.focusEndSound
        breakEndSound = (try? c.decodeIfPresent(SoundChoice.self, forKey: .breakEndSound)) ?? d.breakEndSound
        notificationsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled)) ?? d.notificationsEnabled
        hotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .hotKey)) ?? d.hotKey
        displayMode = (try? c.decodeIfPresent(DisplayMode.self, forKey: .displayMode)) ?? d.displayMode
        pillHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .pillHotKey)) ?? d.pillHotKey
        pauseHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .pauseHotKey)) ?? .none
        extendHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .extendHotKey)) ?? .none
        breakHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .breakHotKey)) ?? .none
        restoreHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .restoreHotKey)) ?? .none
        compactHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .compactHotKey)) ?? .none
        presentHotKey = (try? c.decodeIfPresent(HotKeyPreset.self, forKey: .presentHotKey)) ?? .none
        pillHidden = (try? c.decodeIfPresent(Bool.self, forKey: .pillHidden)) ?? d.pillHidden
        pillCenter = try? c.decodeIfPresent(PillPoint.self, forKey: .pillCenter)
        trackApps = (try? c.decodeIfPresent(Bool.self, forKey: .trackApps)) ?? d.trackApps
        trackBrowserDomains = (try? c.decodeIfPresent(Bool.self, forKey: .trackBrowserDomains)) ?? d.trackBrowserDomains
        distractionThreshold = (try? c.decodeIfPresent(TimeInterval.self, forKey: .distractionThreshold)) ?? d.distractionThreshold
        nudgeOnDistraction = (try? c.decodeIfPresent(Bool.self, forKey: .nudgeOnDistraction)) ?? d.nudgeOnDistraction
        strictMode = (try? c.decodeIfPresent(Bool.self, forKey: .strictMode)) ?? d.strictMode
        fullscreenBreaks = (try? c.decodeIfPresent(Bool.self, forKey: .fullscreenBreaks)) ?? d.fullscreenBreaks
        breakSuggestions = (try? c.decodeIfPresent(Bool.self, forKey: .breakSuggestions)) ?? d.breakSuggestions
        eyeRests = (try? c.decodeIfPresent(Bool.self, forKey: .eyeRests)) ?? d.eyeRests
        lastMinuteReminder = (try? c.decodeIfPresent(Bool.self, forKey: .lastMinuteReminder)) ?? d.lastMinuteReminder
        calendarSuggestions = (try? c.decodeIfPresent(Bool.self, forKey: .calendarSuggestions)) ?? d.calendarSuggestions
        idleThreshold = (try? c.decodeIfPresent(TimeInterval.self, forKey: .idleThreshold)) ?? d.idleThreshold
        rules = (try? c.decodeIfPresent([CategoryRule].self, forKey: .rules)) ?? d.rules
        defaultRulesVersion = (try? c.decodeIfPresent(Int.self, forKey: .defaultRulesVersion)) ?? 0
        friends = (try? c.decodeIfPresent(FriendsSettings.self, forKey: .friends)) ?? d.friends
    }

    public var categorizer: Categorizer { Categorizer(rules: rules) }

    /// Add built-in rules introduced since these settings were saved, without overriding the user's
    /// own choice for the same app or site. Returns true if anything changed.
    @discardableResult
    public mutating func addNewDefaultRules() -> Bool {
        guard defaultRulesVersion < CategoryRule.defaultsVersion else { return false }
        if defaultRulesVersion < 2 {
            for rule in CategoryRule.addedInV2
            where !rules.contains(where: { $0.kind == rule.kind && $0.pattern.lowercased() == rule.pattern.lowercased() }) {
                rules.append(rule)
            }
        }
        defaultRulesVersion = CategoryRule.defaultsVersion
        return true
    }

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
