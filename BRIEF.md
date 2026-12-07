# Focus — personal macOS focus timer (overnight build brief)

You are building, overnight and unattended, a native macOS focus/Pomodoro app for ONE person (Cole) to run on his own Mac. Not for distribution: no App Store, no notarization, no accounts, no backend. Cole wakes up ~8am MT and wants as much done as possible, with an INCREDIBLE, polished UI and functionality that just works.

IMPORTANT ENVIRONMENT FACT: this machine is Linux x86_64. You cannot run Xcode, AppKit, or SwiftUI here. Cole will build it on his Mac (Apple Silicon, recent macOS, Xcode 26). So:
- Write careful, compile-clean Swift 6 / SwiftUI / AppKit code targeting macOS 14+. Be conservative with APIs; avoid anything you're unsure exists. Prefer well-known APIs.
- Structure as a Swift Package with an executable target (Package.swift) that opens directly in Xcode, PLUS a `scripts/make-app.sh` that runs `swift build -c release` and wraps the binary into `Focus.app` (Info.plist with LSUIElement=true, bundle id com.colehollander.focus, icon optional) and copies it to ~/Applications. Also include `scripts/run.sh`.
- Split pure logic (timer engine, session/round state machine, app-usage aggregation, focus score, persistence models) into a separate library target `FocusCore` with NO AppKit/SwiftUI imports, and write XCTest/swift-testing tests for it. Install the Swift Linux toolchain on this box if feasible (e.g. swiftly or the swift.org tarball; you have sudo-less user home, try `curl -L https://swiftlang.github.io/swiftly/swiftly-install.sh` or download a release tarball into ~/swift) and actually `swift build` + `swift test` FocusCore here. Guard platform code with `#if canImport(AppKit)` so the package builds on Linux for the core.
- Re-read every AppKit/SwiftUI file at the end hunting for compile errors (wrong signatures, missing imports, actor isolation issues under Swift 6 strict concurrency — mark UI types @MainActor, use Sendable where needed, or set swift-tools-version 5.10 / language mode 5 if strict concurrency would cause pain).

## The UI to match (from Cole's reference screenshots, described exactly)
Two pieces, dark, glassy, rounded, very Apple/Raycast-quality:
1. **Floating pill** pinned at top-center of the screen, always on top, on all Spaces, non-activating (NSPanel, .nonactivatingPanel, level .statusBar or .floating, collectionBehavior canJoinAllSpaces + fullScreenAuxiliary). Dark translucent capsule containing: small app glyph icon, the countdown "24:49" in medium-weight monospaced digits, a round-progress indicator of dots/dashes (e.g. ●●▬• showing rounds done/current/remaining), (friend avatars in the reference — SKIP friends; instead leave that spot out), a circular pause button, and a small chevron/caret button that expands/collapses the panel below.
2. **Expanded panel** dropping down from the pill: a tall dark card (~480pt wide, big corner radius ~28, subtle border, vibrancy/material background). Contents top to bottom:
   - Header chip: "🍅 Focus · Round 3 of 4" in a pill-shaped capsule (tomato/orange glyph), and a settings gear/hexagon button top-right.
   - Huge timer: "24" in very large bold rounded/SF digits with ":49" smaller and dimmer next to it. To the right, a circular Pause button and a capsule "■ Stop" button.
   - Row: "2 of 4 done" left, "Break at 13:50" right (clock time the break starts, local 24h or locale time), small gray text.
   - Segmented progress bar: 4 segments, completed ones solid white, current partially filled, future dim gray.
   - Tab bar (segmented capsule): **Session**, **Tasks** (Friends and Chat tabs from the reference are NOT needed — replace with **Stats** and optionally **History**).
   - Session tab: card "100% focused   today" with a big green progress bar (focus %), then a list of apps used this session with colored dot, app icon (real app icon via NSWorkspace.icon(forFile:)), app name, minutes, and percentage (e.g. "Claude 11m 17%", "X (Twitter) 10m 15%", "Vercel 10m ..."). Distracting apps' dots are red/orange, focus apps gray/green.
   - Smooth spring animations, hover states, tabular numbers, no jank. Dark mode first-class.

## Functionality (must actually work)
- Pomodoro engine: configurable focus length (default 25m), short break (5m), long break (15m) after N rounds (default 4). Start, pause, resume, stop, skip. Auto-advance with notification + soft sound at transitions (UserNotifications; request permission). Timer must be accurate using wall-clock deadlines, survive sleep/wake.
- Per-app tracking: while in a focus round, sample the frontmost app (NSWorkspace.didActivateApplicationNotification + periodic 1s tick) and accumulate seconds per app bundle id. For browsers (Safari, Chrome, Arc, Brave, Edge), optionally get the active tab's domain via AppleScript (NSAppleScript) — behind a setting, off by default, gracefully handles missing Automation permission — so "x.com" shows as "X (Twitter)" and "vercel.com" as "Vercel".
- Focus allowlist / distraction list: user marks apps/domains as Focus or Distracting in Settings. Focus % = time in non-distracting apps / total. When on a distracting app during focus for >N seconds (default 20s), the pill gently pulses/turns orange and optionally shows a nudge.
- Tasks tab: simple local task list for the session (add, check off, reorder, attach current task to round; current task name shown under the header).
- Stats tab: today's total focus time, rounds completed, focus %, top apps; last 7 days bar chart (Swift Charts).
- Persistence: JSON or SwiftData in Application Support (prefer simple Codable JSON files for robustness). Sessions history kept.
- Settings window (SwiftUI Settings scene or panel): durations, rounds, sounds on/off, launch at login (SMAppService.mainApp), global hotkey to toggle the panel (e.g. ⌥Space via a simple Carbon RegisterEventHotKey wrapper), pill position (top-center default), app categorization list.
- Menu bar extra (MenuBarExtra) with timer + start/stop as a backup control. App is LSUIElement (no Dock icon).
- Keyboard: Space pause/resume when panel focused, Esc collapses.

## Process
- Work in /workspace/focus-app (git repo). Commit after each meaningful milestone with clear messages.
- Keep `STATUS.md` updated: what's done, what's left, known risks, exact morning instructions for Cole (open in Xcode or run scripts/make-app.sh, permissions to grant: Notifications, Automation for browsers).
- Priorities in order: (1) compile-clean core + pill + expanded panel with Session tab matching the UI, timer fully working; (2) app tracking + focus %; (3) Tasks, Stats; (4) settings, hotkey, launch at login, menu bar; (5) browser domains; (6) polish + self-review pass for compile errors.
- Do not stop early. When everything is done and reviewed, write the line `BUILD COMPLETE` at the top of STATUS.md.
- Do not touch anything outside /workspace/focus-app (except installing a Swift toolchain under ~). No network calls except installing tooling/docs.
