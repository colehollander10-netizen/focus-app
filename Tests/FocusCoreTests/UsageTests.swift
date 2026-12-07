import XCTest
@testable import FocusCore

final class UsageTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 2_000_000)

    func testLedgerAccumulatesAndSorts() {
        var l = UsageLedger()
        let claude = UsageKey(bundleID: "com.anthropic.claudefordesktop")
        let x = UsageKey(bundleID: "com.google.Chrome", domain: "https://x.com")
        l.add(claude, appName: "Claude", seconds: 60)
        l.add(x, appName: "Google Chrome", seconds: 30)
        l.add(claude, appName: "Claude", seconds: 10)
        l.add(x, appName: "Google Chrome", seconds: 0) // ignored
        XCTAssertEqual(l.total, 100)
        XCTAssertEqual(l.sorted.map(\.displayName), ["Claude", "X (Twitter)"])
        XCTAssertEqual(l.sorted.first?.seconds, 70)
    }

    func testLedgerMerge() {
        var a = UsageLedger(), b = UsageLedger()
        a.add(UsageKey(bundleID: "a"), appName: "A", seconds: 5)
        b.add(UsageKey(bundleID: "a"), appName: "A", seconds: 7)
        b.add(UsageKey(bundleID: "b"), appName: "B", seconds: 1)
        a.merge(b)
        XCTAssertEqual(a.entries["a"]?.seconds, 12)
        XCTAssertEqual(a.total, 13)
    }

    func testSamplerCapsGaps() {
        var s = UsageSampler(maxGap: 5)
        XCTAssertEqual(s.sample(at: t0), 0)
        XCTAssertEqual(s.sample(at: t0 + 1), 1)
        XCTAssertEqual(s.sample(at: t0 + 3600), 5) // slept
        XCTAssertEqual(s.sample(at: t0 + 3599), 0) // clock went backwards
        s.reset()
        XCTAssertEqual(s.sample(at: t0 + 4000), 0)
    }

    func testCategorizerDomainBeatsApp() {
        let c = Categorizer(rules: [
            .app("com.google.Chrome", "Chrome", .focus),
            .domain("x.com", .distracting),
            .domain("google.com", .focus),
            .domain("mail.google.com", .distracting),
        ])
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.google.Chrome", domain: "x.com")), .distracting)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.google.Chrome")), .focus)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.google.Chrome", domain: "mail.google.com")), .distracting)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.google.Chrome", domain: "docs.google.com")), .focus)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.google.Chrome", domain: "unknown.dev")), .focus) // falls back to app
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.other")), .neutral)
        XCTAssertNil(c.category(forDomain: "com"))
    }

    func testCategorizerIsCaseInsensitive() {
        let c = Categorizer(rules: [.app("com.Apple.MobileSMS", "Messages", .distracting), .domain("WWW.Reddit.com", .distracting)])
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.apple.mobilesms")), .distracting)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "x", domain: "old.reddit.com")), .distracting)
    }

    func testFocusBreakdown() {
        let c = Categorizer(rules: [.domain("x.com", .distracting), .app("focus.app", "F", .focus)])
        let entries = [
            UsageEntry(key: UsageKey(bundleID: "focus.app"), appName: "F", seconds: 60),
            UsageEntry(key: UsageKey(bundleID: "neutral.app"), appName: "N", seconds: 20),
            UsageEntry(key: UsageKey(bundleID: "browser", domain: "x.com"), appName: "B", seconds: 20),
        ]
        let b = FocusBreakdown.of(entries, using: c)
        XCTAssertEqual(b.focused, 80)
        XCTAssertEqual(b.distracting, 20)
        XCTAssertEqual(b.percent, 80)
        XCTAssertEqual(FocusBreakdown().percent, 100)
    }

    func testDistractionMonitor() {
        var m = DistractionMonitor(threshold: 20)
        XCTAssertEqual(m.update(isDistracting: false, at: t0), .focused)
        XCTAssertEqual(m.update(isDistracting: true, at: t0), .drifting(seconds: 0))
        XCTAssertEqual(m.update(isDistracting: true, at: t0 + 19), .drifting(seconds: 19))
        XCTAssertEqual(m.update(isDistracting: true, at: t0 + 21), .distracted(seconds: 21))
        XCTAssertEqual(m.update(isDistracting: false, at: t0 + 22), .focused)
        XCTAssertEqual(m.update(isDistracting: true, at: t0 + 23), .drifting(seconds: 0))
    }

    func testDefaultRulesClassifyCommonSites() {
        let c = Categorizer(rules: CategoryRule.defaults)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.apple.Safari", domain: "x.com")), .distracting)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.apple.Safari", domain: "www.youtube.com")), .distracting)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.apple.Safari", domain: "vercel.com")), .focus)
        XCTAssertEqual(c.category(for: UsageKey(bundleID: "com.apple.dt.Xcode")), .focus)
    }
}
