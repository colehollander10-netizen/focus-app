import XCTest
@testable import FocusCore

final class DomainTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(DomainNames.normalize("https://www.X.com/home?x=1"), "x.com")
        XCTAssertEqual(DomainNames.normalize("m.youtube.com"), "youtube.com")
        XCTAssertEqual(DomainNames.normalize("localhost:3000"), "localhost")
        XCTAssertEqual(DomainNames.normalize("www.com"), "www.com") // don't strip to a bare TLD
        XCTAssertEqual(DomainNames.normalize(" vercel.com. "), "vercel.com")
    }

    func testDomainFromURL() {
        XCTAssertEqual(DomainNames.domain(fromURL: "https://x.com/elonmusk/status/1"), "x.com")
        XCTAssertEqual(DomainNames.domain(fromURL: "https://vercel.com/dashboard"), "vercel.com")
        XCTAssertEqual(DomainNames.domain(fromURL: "http://localhost:3000/"), "localhost")
        XCTAssertNil(DomainNames.domain(fromURL: "about:blank"))
        XCTAssertNil(DomainNames.domain(fromURL: "chrome://newtab/"))
        XCTAssertNil(DomainNames.domain(fromURL: "file:///Users/cole/a.html"))
        XCTAssertNil(DomainNames.domain(fromURL: ""))
    }

    func testDisplayNames() {
        XCTAssertEqual(DomainNames.displayName(for: "x.com"), "X (Twitter)")
        XCTAssertEqual(DomainNames.displayName(for: "vercel.com"), "Vercel")
        XCTAssertEqual(DomainNames.displayName(for: "gist.github.com"), "GitHub")
        XCTAssertEqual(DomainNames.displayName(for: "blog.example.co.uk"), "Example")
        XCTAssertEqual(DomainNames.displayName(for: "tailwindcss.com"), "Tailwindcss")
    }

    func testBrowserScripts() {
        XCTAssertEqual(Browser(bundleID: "com.apple.Safari"), .safari)
        XCTAssertNil(Browser(bundleID: "com.apple.dt.Xcode"))
        XCTAssertTrue(Browser.safari.activeTabScript.contains("current tab"))
        XCTAssertTrue(Browser.arc.activeTabScript.contains("active tab"))
        XCTAssertTrue(Browser.chrome.activeTabScript.contains("com.google.Chrome"))
    }

    func testTimeText() {
        XCTAssertEqual(TimeText.clock(25 * 60), "25:00")
        XCTAssertEqual(TimeText.clock(24 * 60 + 48.2), "24:49")
        XCTAssertEqual(TimeText.clock(0), "00:00")
        XCTAssertEqual(TimeText.clock(-3), "00:00")
        XCTAssertEqual(TimeText.clock(3723), "1:02:03")
        XCTAssertEqual(TimeText.clockParts(24 * 60 + 49).major, "24")
        XCTAssertEqual(TimeText.clockParts(24 * 60 + 49).minor, ":49")
        XCTAssertEqual(TimeText.short(45), "45s")
        XCTAssertEqual(TimeText.short(11 * 60 + 5), "11m")
        XCTAssertEqual(TimeText.short(65 * 60), "1h 5m")
        XCTAssertEqual(TimeText.short(120 * 60), "2h")
        XCTAssertEqual(TimeText.short(.nan), "0m")
    }
}
