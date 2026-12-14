import Foundation

/// Whether the current phase is counting down.
public enum RunState: Codable, Equatable, Sendable {
    /// The current phase has not been started (fresh, or waiting after an auto-advance with auto-start off).
    case idle
    /// Counting down towards a wall-clock deadline. Using a deadline (not a tick counter)
    /// keeps the timer accurate across sleep/wake and main-thread stalls.
    case running(deadline: Date)
    /// Paused with the given time left.
    case paused(remaining: TimeInterval)
}

/// Something that happened as the result of driving the engine.
public enum EngineEvent: Equatable, Sendable {
    /// A phase ended. `natural` is false when it was skipped or stopped early.
    case phaseEnded(PhaseSummary)
    /// A new phase began counting down.
    case phaseStarted(phase: Phase, round: Int, at: Date)
    /// The next phase is ready but waiting for the user to press start.
    case phaseReady(phase: Phase, round: Int)
}

public struct PhaseSummary: Equatable, Sendable {
    public var phase: Phase
    public var round: Int
    public var startedAt: Date
    public var endedAt: Date
    public var planned: TimeInterval
    /// Time actually spent counting down (excludes pauses).
    public var elapsed: TimeInterval
    public var natural: Bool
    public var stopped: Bool

    public init(phase: Phase, round: Int, startedAt: Date, endedAt: Date, planned: TimeInterval, elapsed: TimeInterval, natural: Bool, stopped: Bool) {
        self.phase = phase
        self.round = round
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.planned = planned
        self.elapsed = elapsed
        self.natural = natural
        self.stopped = stopped
    }
}

/// Pure Pomodoro state machine. All time-dependent methods take `now` so it is fully testable.
public struct TimerEngine: Codable, Equatable, Sendable {
    public var config: TimerConfig
    public private(set) var phase: Phase = .focus
    public private(set) var runState: RunState = .idle
    /// 1-based index of the focus round within the current set.
    public private(set) var round: Int = 1
    /// Focus rounds completed in the current set.
    public private(set) var completedRounds: Int = 0
    /// When the current phase was first started (nil while idle).
    public private(set) var phaseStartedAt: Date?
    /// Planned length of the current phase, fixed when it starts.
    public private(set) var phaseDuration: TimeInterval
    /// If a running phase's deadline was missed by more than this, the next phase starts at
    /// "now" rather than at the old deadline (e.g. after the Mac slept through it).
    public static let catchUpTolerance: TimeInterval = 5

    public init(config: TimerConfig = .default) {
        self.config = config
        self.phaseDuration = config.duration(for: .focus)
    }

    // MARK: - Derived state

    public var isRunning: Bool { if case .running = runState { return true } else { return false } }
    public var isPaused: Bool { if case .paused = runState { return true } else { return false } }
    public var isIdle: Bool { runState == .idle }
    /// True when nothing at all is in progress: idle on round 1 with no rounds done.
    public var isFresh: Bool { isIdle && phase == .focus && round == 1 && completedRounds == 0 }

    public func remaining(at now: Date) -> TimeInterval {
        switch runState {
        case .idle: return phaseDuration
        case .paused(let remaining): return max(0, remaining)
        case .running(let deadline): return max(0, deadline.timeIntervalSince(now))
        }
    }

    public func elapsed(at now: Date) -> TimeInterval {
        max(0, phaseDuration - remaining(at: now))
    }

    /// 0...1 progress through the current phase.
    public func progress(at now: Date) -> Double {
        guard phaseDuration > 0 else { return 0 }
        return min(1, max(0, elapsed(at: now) / phaseDuration))
    }

    /// Wall-clock time the current phase will end, if it is running.
    public func phaseEndDate(at now: Date) -> Date? {
        if case .running(let deadline) = runState { return deadline }
        return nil
    }

    /// The phase that follows the current one.
    public var nextPhase: Phase {
        switch phase {
        case .focus: return completedRounds + 1 >= config.rounds ? .longBreak : .shortBreak
        case .shortBreak, .longBreak: return .focus
        }
    }

    // MARK: - Commands

    /// Start the current phase (from idle) or resume it (from paused). No-op while running.
    @discardableResult
    public mutating func start(at now: Date) -> [EngineEvent] {
        switch runState {
        case .running:
            return []
        case .paused:
            resume(at: now)
            return []
        case .idle:
            phaseDuration = config.duration(for: phase)
            phaseStartedAt = now
            runState = .running(deadline: now.addingTimeInterval(phaseDuration))
            return [.phaseStarted(phase: phase, round: round, at: now)]
        }
    }

    public mutating func pause(at now: Date) {
        guard case .running(let deadline) = runState else { return }
        runState = .paused(remaining: max(0, deadline.timeIntervalSince(now)))
    }

    public mutating func resume(at now: Date) {
        guard case .paused(let remaining) = runState else { return }
        runState = .running(deadline: now.addingTimeInterval(remaining))
    }

    @discardableResult
    public mutating func togglePause(at now: Date) -> [EngineEvent] {
        switch runState {
        case .running: pause(at: now); return []
        case .paused: resume(at: now); return []
        case .idle: return start(at: now)
        }
    }

    /// Stop everything and reset to a fresh set. Returns the summary of the abandoned phase, if one was underway.
    @discardableResult
    public mutating func stop(at now: Date) -> [EngineEvent] {
        var events: [EngineEvent] = []
        if !isIdle, let started = phaseStartedAt {
            events.append(.phaseEnded(PhaseSummary(
                phase: phase, round: round, startedAt: started, endedAt: now,
                planned: phaseDuration, elapsed: elapsed(at: now), natural: false, stopped: true)))
        }
        phase = .focus
        round = 1
        completedRounds = 0
        runState = .idle
        phaseStartedAt = nil
        phaseDuration = config.duration(for: .focus)
        return events
    }

    /// End the current phase early and advance to the next one. A skipped focus round still counts as done.
    @discardableResult
    public mutating func skip(at now: Date) -> [EngineEvent] {
        finishPhase(endedAt: now, natural: false, now: now)
    }

    /// Advance the clock. Call frequently (e.g. every 0.5 s) and on wake from sleep.
    @discardableResult
    public mutating func tick(at now: Date) -> [EngineEvent] {
        guard case .running(let deadline) = runState, now >= deadline else { return [] }
        return finishPhase(endedAt: deadline, natural: true, now: now)
    }

    /// Start a single custom round without changing future rounds.
    public mutating func startFocus(for duration: TimeInterval, at now: Date) -> [EngineEvent] {
        guard phase == .focus, isIdle, duration.isFinite, duration > 0 else { return [] }
        let events = start(at: now)
        phaseDuration = duration
        runState = .running(deadline: now.addingTimeInterval(duration))
        return events
    }

    /// Treat inactive time as a pause, keeping the planned length unchanged.
    public mutating func excludeIdle(_ seconds: TimeInterval, at now: Date) {
        let amount = min(elapsed(at: now), seconds)
        guard phase == .focus, amount > 0 else { return }
        switch runState {
        case .running(let end): runState = .running(deadline: end.addingTimeInterval(amount))
        case .paused(let left): runState = .paused(remaining: left + amount)
        case .idle: break
        }
    }

    /// Apply a new config. The running phase keeps its length; idle phases pick up the new duration.
    public mutating func updateConfig(_ newConfig: TimerConfig) {
        config = newConfig
        if isIdle { phaseDuration = config.duration(for: phase) }
        if completedRounds >= config.rounds && phase == .focus {
            completedRounds = config.rounds - 1
            round = config.rounds
        }
        round = min(round, config.rounds)
    }

    // MARK: - Transitions

    private mutating func finishPhase(endedAt: Date, natural: Bool, now: Date) -> [EngineEvent] {
        var events: [EngineEvent] = []
        let started = phaseStartedAt ?? endedAt
        let elapsedTime = natural ? phaseDuration : elapsed(at: now)
        events.append(.phaseEnded(PhaseSummary(
            phase: phase, round: round, startedAt: started, endedAt: endedAt,
            planned: phaseDuration, elapsed: elapsedTime, natural: natural, stopped: false)))

        let wasRunning = isRunning || isPaused
        let next = nextPhase
        switch phase {
        case .focus:
            completedRounds = min(completedRounds + 1, config.rounds)
        case .shortBreak:
            round = min(round + 1, config.rounds)
        case .longBreak:
            round = 1
            completedRounds = 0
        }
        phase = next
        phaseDuration = config.duration(for: next)
        phaseStartedAt = nil
        runState = .idle

        // Auto-advance only if the previous phase was actually in progress.
        if wasRunning && config.autoStarts(next) {
            // Chain from the old deadline so back-to-back phases don't drift, unless we're
            // far past it (slept through it), in which case start fresh from now.
            let startAt = (natural && now.timeIntervalSince(endedAt) <= Self.catchUpTolerance) ? endedAt : now
            events += start(at: startAt)
        } else {
            events.append(.phaseReady(phase: next, round: round))
        }
        return events
    }
}

extension TimerEngine {
    /// Put the current phase back to "not started" (full length) without changing round counters.
    /// Used when restoring a stale session so the timer doesn't silently keep running.
    public mutating func resetPhase() {
        runState = .idle
        phaseStartedAt = nil
        phaseDuration = config.duration(for: phase)
    }

    /// Edit only the time left. Preserve work already credited and the pause state.
    public mutating func setRemaining(_ seconds: TimeInterval, at now: Date) {
        guard !isIdle, seconds.isFinite, seconds >= 1, remaining(at: now) > 0 else { return }
        phaseDuration = elapsed(at: now) + seconds
        runState = isPaused ? .paused(remaining: seconds) : .running(deadline: now.addingTimeInterval(seconds))
    }

    /// Add time to the phase in progress (running or paused). Returns false when nothing is in progress.
    @discardableResult
    public mutating func extend(by seconds: TimeInterval) -> Bool {
        switch runState {
        case .running(let deadline): runState = .running(deadline: deadline.addingTimeInterval(seconds))
        case .paused(let remaining): runState = .paused(remaining: remaining + seconds)
        case .idle: return false
        }
        phaseDuration += seconds
        return true
    }
}
