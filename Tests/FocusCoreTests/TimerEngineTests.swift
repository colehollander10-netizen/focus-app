import XCTest
@testable import FocusCore

final class TimerEngineTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let config = TimerConfig(focusDuration: 100, shortBreakDuration: 10, longBreakDuration: 30, roundsPerSet: 3, autoStartBreaks: true, autoStartFocus: true)

    func testFreshEngine() {
        let e = TimerEngine(config: config)
        XCTAssertTrue(e.isFresh)
        XCTAssertEqual(e.phase, .focus)
        XCTAssertEqual(e.remaining(at: t0), 100)
        XCTAssertEqual(e.progress(at: t0), 0)
    }

    func testStartCountsDownAgainstWallClock() {
        var e = TimerEngine(config: config)
        let events = e.start(at: t0)
        XCTAssertEqual(events, [.phaseStarted(phase: .focus, round: 1, at: t0)])
        XCTAssertEqual(e.remaining(at: t0 + 40), 60)
        XCTAssertEqual(e.progress(at: t0 + 25), 0.25, accuracy: 1e-9)
        XCTAssertEqual(e.phaseEndDate(at: t0), t0 + 100)
        XCTAssertTrue(e.tick(at: t0 + 99.9).isEmpty)
    }

    func testPauseAndResumePreserveRemaining() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        e.pause(at: t0 + 30)
        XCTAssertTrue(e.isPaused)
        XCTAssertEqual(e.remaining(at: t0 + 500), 70) // paused time doesn't count
        XCTAssertTrue(e.tick(at: t0 + 500).isEmpty)
        e.resume(at: t0 + 500)
        XCTAssertEqual(e.remaining(at: t0 + 510), 60)
        XCTAssertEqual(e.phaseEndDate(at: t0 + 500), t0 + 570)
    }

    func testTogglePause() {
        var e = TimerEngine(config: config)
        e.togglePause(at: t0)
        XCTAssertTrue(e.isRunning)
        e.togglePause(at: t0 + 1)
        XCTAssertTrue(e.isPaused)
        e.togglePause(at: t0 + 2)
        XCTAssertTrue(e.isRunning)
    }

    func testFocusCompletesIntoShortBreakAndChainsFromDeadline() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        let events = e.tick(at: t0 + 100.4)
        guard case .phaseEnded(let summary) = events.first else { return XCTFail("expected phaseEnded") }
        XCTAssertEqual(summary.phase, .focus)
        XCTAssertTrue(summary.natural)
        XCTAssertEqual(summary.elapsed, 100)
        XCTAssertEqual(summary.endedAt, t0 + 100)
        XCTAssertEqual(events.last, .phaseStarted(phase: .shortBreak, round: 1, at: t0 + 100))
        XCTAssertEqual(e.phase, .shortBreak)
        XCTAssertEqual(e.completedRounds, 1)
        XCTAssertEqual(e.round, 1)
        // Break started at the old deadline, not at tick time: no drift.
        XCTAssertEqual(e.remaining(at: t0 + 105), 5)
    }

    func testFullSetEndsWithLongBreakThenResets() {
        var e = TimerEngine(config: config)
        var now = t0
        e.start(at: now)
        var phases: [Phase] = []
        for _ in 0..<6 {
            now = e.phaseEndDate(at: now)!
            e.tick(at: now)
            phases.append(e.phase)
        }
        XCTAssertEqual(phases, [.shortBreak, .focus, .shortBreak, .focus, .longBreak, .focus])
        XCTAssertEqual(e.round, 1)
        XCTAssertEqual(e.completedRounds, 0)
    }

    func testRoundCounterDuringSet() {
        var e = TimerEngine(config: config)
        var now = t0
        e.start(at: now)
        now = now + 100; e.tick(at: now) // focus 1 done -> break
        now = now + 10; e.tick(at: now)  // break done -> focus 2
        XCTAssertEqual(e.phase, .focus)
        XCTAssertEqual(e.round, 2)
        XCTAssertEqual(e.completedRounds, 1)
        XCTAssertEqual(e.nextPhase, .shortBreak)
        now = now + 100; e.tick(at: now)
        now = now + 10; e.tick(at: now)
        XCTAssertEqual(e.round, 3)
        XCTAssertEqual(e.nextPhase, .longBreak)
    }

    func testNoAutoStartWaitsForUser() {
        var cfg = config
        cfg.autoStartBreaks = false
        var e = TimerEngine(config: cfg)
        e.start(at: t0)
        let events = e.tick(at: t0 + 100)
        XCTAssertEqual(events.last, .phaseReady(phase: .shortBreak, round: 1))
        XCTAssertTrue(e.isIdle)
        XCTAssertFalse(e.isFresh)
        XCTAssertEqual(e.remaining(at: t0 + 1000), 10)
        e.start(at: t0 + 1000)
        XCTAssertEqual(e.remaining(at: t0 + 1004), 6)
    }

    func testSleepingThroughDeadlineStartsNextPhaseFromNow() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        let wake = t0 + 3600
        let events = e.tick(at: wake)
        guard case .phaseEnded(let summary) = events.first else { return XCTFail() }
        XCTAssertEqual(summary.endedAt, t0 + 100)
        XCTAssertEqual(e.phase, .shortBreak)
        XCTAssertEqual(e.remaining(at: wake), 10)
    }

    func testSkipFocusCountsRoundAndRecordsPartialElapsed() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        let events = e.skip(at: t0 + 40)
        guard case .phaseEnded(let s) = events.first else { return XCTFail() }
        XCTAssertFalse(s.natural)
        XCTAssertEqual(s.elapsed, 40)
        XCTAssertEqual(e.completedRounds, 1)
        XCTAssertEqual(e.phase, .shortBreak)
        XCTAssertTrue(e.isRunning)
        XCTAssertEqual(e.remaining(at: t0 + 41), 9)
    }

    func testSkipWhileIdleDoesNotAutoStart() {
        var e = TimerEngine(config: config)
        e.skip(at: t0)
        XCTAssertEqual(e.phase, .shortBreak)
        XCTAssertTrue(e.isIdle)
    }

    func testStopResetsAndReportsAbandonedPhase() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        e.tick(at: t0 + 100)
        e.tick(at: t0 + 110)
        let events = e.stop(at: t0 + 150)
        guard case .phaseEnded(let s) = events.first else { return XCTFail() }
        XCTAssertTrue(s.stopped)
        XCTAssertEqual(s.round, 2)
        XCTAssertEqual(s.elapsed, 40, accuracy: 1e-9)
        XCTAssertTrue(e.isFresh)
        XCTAssertTrue(e.stop(at: t0 + 200).isEmpty)
    }

    func testUpdateConfigWhileIdleChangesDuration() {
        var e = TimerEngine(config: config)
        var c = config
        c.focusDuration = 50
        e.updateConfig(c)
        XCTAssertEqual(e.remaining(at: t0), 50)
    }

    func testUpdateConfigWhileRunningKeepsCurrentPhaseLength() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        var c = config
        c.focusDuration = 50
        e.updateConfig(c)
        XCTAssertEqual(e.remaining(at: t0 + 10), 90)
    }

    func testShrinkingRoundsClampsCounters() {
        var e = TimerEngine(config: config)
        var now = t0
        e.start(at: now)
        for _ in 0..<4 { now = e.phaseEndDate(at: now)!; e.tick(at: now) } // focus round 3
        XCTAssertEqual(e.round, 3)
        var c = config
        c.roundsPerSet = 2
        e.updateConfig(c)
        XCTAssertEqual(e.round, 2)
        XCTAssertLessThan(e.completedRounds, 2)
    }

    func testEngineRoundTripsThroughJSON() throws {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        e.pause(at: t0 + 12)
        let data = try JSONEncoder().encode(e)
        let decoded = try JSONDecoder().decode(TimerEngine.self, from: data)
        XCTAssertEqual(decoded, e)
        XCTAssertEqual(decoded.remaining(at: t0 + 999), 88)
    }

    func testConfigDecodesWithMissingKeys() throws {
        let json = #"{"focusDuration": 600}"#.data(using: .utf8)!
        let c = try JSONDecoder().decode(TimerConfig.self, from: json)
        XCTAssertEqual(c.focusDuration, 600)
        XCTAssertEqual(c.roundsPerSet, 4)
        XCTAssertTrue(c.autoStartBreaks)
    }

    func testResetPhaseKeepsRoundCounters() {
        var e = TimerEngine(config: config)
        e.start(at: t0)
        e.tick(at: t0 + 100) // into short break, running
        e.resetPhase()
        XCTAssertTrue(e.isIdle)
        XCTAssertEqual(e.phase, .shortBreak)
        XCTAssertEqual(e.completedRounds, 1)
        XCTAssertEqual(e.remaining(at: t0 + 5000), 10)
    }
}
