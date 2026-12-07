import Foundation

/// One segment of the Pomodoro cycle.
public enum Phase: String, Codable, Sendable, CaseIterable {
    case focus
    case shortBreak
    case longBreak

    public var isBreak: Bool { self != .focus }

    public var title: String {
        switch self {
        case .focus: return "Focus"
        case .shortBreak: return "Short Break"
        case .longBreak: return "Long Break"
        }
    }

    public var emoji: String {
        switch self {
        case .focus: return "🍅"
        case .shortBreak: return "☕️"
        case .longBreak: return "🌿"
        }
    }
}

/// Durations and auto-advance behaviour for the timer engine.
public struct TimerConfig: Codable, Equatable, Sendable {
    public var focusDuration: TimeInterval
    public var shortBreakDuration: TimeInterval
    public var longBreakDuration: TimeInterval
    public var roundsPerSet: Int
    public var autoStartBreaks: Bool
    public var autoStartFocus: Bool

    public init(
        focusDuration: TimeInterval = 25 * 60,
        shortBreakDuration: TimeInterval = 5 * 60,
        longBreakDuration: TimeInterval = 15 * 60,
        roundsPerSet: Int = 4,
        autoStartBreaks: Bool = true,
        autoStartFocus: Bool = true
    ) {
        self.focusDuration = focusDuration
        self.shortBreakDuration = shortBreakDuration
        self.longBreakDuration = longBreakDuration
        self.roundsPerSet = roundsPerSet
        self.autoStartBreaks = autoStartBreaks
        self.autoStartFocus = autoStartFocus
    }

    public static let `default` = TimerConfig()

    public func duration(for phase: Phase) -> TimeInterval {
        switch phase {
        case .focus: return max(1, focusDuration)
        case .shortBreak: return max(1, shortBreakDuration)
        case .longBreak: return max(1, longBreakDuration)
        }
    }

    /// Rounds per set, clamped to a sane range.
    public var rounds: Int { min(max(roundsPerSet, 1), 12) }

    public func autoStarts(_ phase: Phase) -> Bool {
        phase == .focus ? autoStartFocus : autoStartBreaks
    }

    private enum CodingKeys: String, CodingKey {
        case focusDuration, shortBreakDuration, longBreakDuration, roundsPerSet, autoStartBreaks, autoStartFocus
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TimerConfig()
        focusDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .focusDuration) ?? d.focusDuration
        shortBreakDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .shortBreakDuration) ?? d.shortBreakDuration
        longBreakDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .longBreakDuration) ?? d.longBreakDuration
        roundsPerSet = try c.decodeIfPresent(Int.self, forKey: .roundsPerSet) ?? d.roundsPerSet
        autoStartBreaks = try c.decodeIfPresent(Bool.self, forKey: .autoStartBreaks) ?? d.autoStartBreaks
        autoStartFocus = try c.decodeIfPresent(Bool.self, forKey: .autoStartFocus) ?? d.autoStartFocus
    }
}
