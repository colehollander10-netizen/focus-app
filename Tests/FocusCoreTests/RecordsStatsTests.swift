import XCTest
@testable import FocusCore

final class RecordsStatsTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }()

    func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    func record(day: Int, hour: Int, focus: TimeInterval, completed: Bool = true, usage: [UsageEntry] = []) -> RoundRecord {
        RoundRecord(startedAt: date(day, hour), endedAt: date(day, hour) + focus, plannedSeconds: 1500,
                    focusSeconds: focus, completed: completed, roundIndex: 1, usage: usage)
    }

    func testTodaySummaryIncludesInProgressRound() {
        let c = Categorizer(rules: [.domain("x.com", .distracting)])
        let x = UsageEntry(key: UsageKey(bundleID: "b", domain: "x.com"), appName: "B", seconds: 300)
        let code = UsageEntry(key: UsageKey(bundleID: "code"), appName: "Code", seconds: 1200)
        let records = [
            record(day: 6, hour: 9, focus: 1500, usage: [code, x]),
            record(day: 6, hour: 10, focus: 600, completed: false),
            record(day: 5, hour: 9, focus: 1500),
        ]
        var extra = UsageLedger()
        extra.add(code.key, appName: "Code", seconds: 300)
        let s = StatsCalculator.summary(records: records, on: date(6, 12), categorizer: c, extraUsage: extra, extraFocus: 300, calendar: calendar)
        XCTAssertEqual(s.focusSeconds, 2400)
        XCTAssertEqual(s.rounds, 1)
        XCTAssertEqual(s.breakdown.percent, 83) // 1500 / 1800
        XCTAssertEqual(s.topApps.first?.displayName, "Code")
        XCTAssertEqual(s.streakDays, 2)
    }

    func testLastSevenDays() {
        let records = [record(day: 6, hour: 9, focus: 1500), record(day: 6, hour: 11, focus: 1500), record(day: 2, hour: 9, focus: 600)]
        let days = StatsCalculator.lastDays(7, records: records, endingAt: date(6, 20), categorizer: Categorizer(rules: []), calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.last?.focusSeconds, 3000)
        XCTAssertEqual(days.last?.rounds, 2)
        XCTAssertEqual(days.first?.day, calendar.date(from: DateComponents(year: 2026, month: 11, day: 30)))
        XCTAssertEqual(days[2].focusSeconds, 600)
    }
}

final class TaskListTests: XCTestCase {
    func testAddSetsFirstAsCurrentAndKeepsOpenAboveDone() {
        var l = TaskList()
        let a = l.add("Write brief")!
        XCTAssertEqual(l.currentTaskID, a.id)
        XCTAssertNil(l.add("   "))
        let b = l.add("Ship pill")!
        l.toggleDone(a.id)
        XCTAssertEqual(l.currentTaskID, b.id) // completing current moves to next open
        let c = l.add("Stats tab")!
        XCTAssertEqual(l.items.map(\.id), [b.id, c.id, a.id])
        XCTAssertEqual(l.openCount, 2)
    }

    func testMoveOnMoveSemantics() {
        var l = TaskList()
        let ids = ["a", "b", "c", "d"].map { l.add($0)!.id }
        l.move(fromOffsets: IndexSet(integer: 0), toOffset: 3) // a after c
        XCTAssertEqual(l.items.map(\.title), ["b", "c", "a", "d"])
        l.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
        XCTAssertEqual(l.items.map(\.title), ["d", "b", "c", "a"])
        l.move(ids[1], by: 1)
        XCTAssertEqual(l.items.map(\.title), ["d", "c", "b", "a"])
        l.move(ids[3], by: -10)
        XCTAssertEqual(l.items.first?.title, "d")
    }

    func testCreditRemoveAndClear() {
        var l = TaskList()
        let a = l.add("a")!
        l.creditPomodoro()
        l.creditPomodoro()
        XCTAssertEqual(l.currentTask?.pomodoros, 2)
        let b = l.add("b")!
        l.toggleDone(b.id)
        l.clearCompleted()
        XCTAssertEqual(l.items.count, 1)
        l.remove(a.id)
        XCTAssertNil(l.currentTaskID)
        l.setCurrent(UUID())
        XCTAssertNil(l.currentTaskID)
    }
}

final class StoreTests: XCTestCase {
    func testRoundTripAndCorruptFileIsMovedAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("focus-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONStore(directory: dir)
        var settings = AppSettings()
        settings.timer.focusDuration = 50 * 60
        settings.setRule(.domain("x.com", .focus))
        try store.save(settings, to: StoreFile.settings)
        let loaded = store.load(AppSettings.self, from: StoreFile.settings)
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded?.categorizer.category(forDomain: "x.com"), .focus)

        try "{ not json".data(using: .utf8)!.write(to: store.url(for: StoreFile.tasks))
        XCTAssertNil(store.load(TaskList.self, from: StoreFile.tasks))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(files.contains { $0.hasPrefix("tasks.json.corrupt-") })
        XCTAssertFalse(files.contains(StoreFile.tasks))
    }

    func testSettingsDecodeFromPartialJSON() throws {
        let json = #"{"soundsEnabled": false, "hotKey": "bogus", "timer": {"roundsPerSet": 6}}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(AppSettings.self, from: json)
        XCTAssertFalse(s.soundsEnabled)
        XCTAssertEqual(s.hotKey, .optionSpace) // unknown value falls back
        XCTAssertEqual(s.timer.roundsPerSet, 6)
        XCTAssertEqual(s.timer.focusDuration, 1500)
        XCTAssertFalse(s.rules.isEmpty)
    }

    func testSnapshotRoundTrip() throws {
        var engine = TimerEngine()
        engine.start(at: Date(timeIntervalSince1970: 100))
        var usage = UsageLedger()
        usage.add(UsageKey(bundleID: "a", domain: "x.com"), appName: "A", seconds: 3)
        let snap = SessionSnapshot(engine: engine, roundUsage: usage, sessionUsage: usage, sessionStartedAt: Date(timeIntervalSince1970: 100), roundAwaySeconds: 0, savedAt: Date(timeIntervalSince1970: 200))
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try d.decode(SessionSnapshot.self, from: e.encode(snap)), snap)
    }
}
