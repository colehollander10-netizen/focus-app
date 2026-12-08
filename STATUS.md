BUILD COMPLETE

> **Update 2026-12-08:** the floating pill is gone. Focus now lives in the menu bar (see README). Notes below about the pill are historical.

# Focus — build status

_Last updated 2026-12-07. Every priority in BRIEF.md is implemented. Two review passes on the macOS layer
(one by an independent reviewer); FocusCore is compiled and tested on Linux._

## Morning instructions (Cole)

```bash
cd focus-app
scripts/make-app.sh --open      # release build → build/Focus.app → ~/Applications/Focus.app, then launch
# or
scripts/run.sh                  # same thing
scripts/run.sh --dev            # quick `swift run` without a bundle (no notifications / login item)
swift test                      # FocusCore unit tests
```

Or open `Package.swift` in Xcode 26, pick the **Focus** scheme, and Run. Running from Xcode/`swift run` has no
app bundle, so notifications and launch-at-login are disabled (it guards against that instead of crashing). Use
`make-app.sh` for the real thing.

**If the build fails:** the macOS UI code was written on a Linux box where AppKit/SwiftUI can't compile.
FocusCore is compiled and tested; the app layer has been reviewed line by line but not compiled. Expect at most a
handful of small fixes. Paste the errors into Claude and they'll be quick.

### Permissions to grant on first run
1. **Notifications**: macOS asks on first launch. Allow it for the transition banners.
2. **Automation (browsers)**: only if you turn on *Settings › Tracking › Track website domains*. macOS asks once
   per browser ("Focus wants to control Safari/Chrome/Arc…"). If you deny it, the Session tab shows a hint with a
   button that opens *Privacy & Security › Automation*.
3. **Login Items**: *Settings › General › Launch at login*. macOS may ask you to approve it in
   *System Settings › General › Login Items*.

Builds are signed with your *Apple Development* certificate if one is in the keychain, otherwise ad-hoc. With
ad-hoc signing, macOS may ask for Automation permission again after each rebuild.

### Using it
- The **pill** sits top-center on every Space and in full-screen apps. Click it (or the chevron) to expand.
- **⌥Space** (configurable) toggles the panel from anywhere and focuses it.
- With the panel focused: **Space** = pause/resume, **Esc** = collapse, **⌘,** = settings.
- Right-click the pill or the big timer for Start/Pause/Skip/Stop/Settings/Quit. The menu bar icon has the same controls.
- Right-click any app row in the Session tab to mark it Focus / Neutral / Distracting.

## Done
- **FocusCore** (pure Swift, no AppKit; builds and tests on Linux with Swift 6.1.2, 39 XCTest cases passing)
  - `TimerEngine`: focus / short / long break state machine on wall-clock deadlines. Start/pause/resume/stop/skip,
    auto-advance (configurable per phase), no drift between chained phases, recovers correctly after sleeping
    through a deadline, Codable for restoring after a relaunch.
  - `UsageLedger` + `UsageSampler`: per-app/per-domain seconds, with gaps capped so sleep isn't counted.
  - `Categorizer` + `CategoryRule`: app (bundle id) and domain rules; most specific subdomain wins; domain beats app.
    Sensible defaults (x.com/youtube/reddit… distracting; Xcode/Terminal/Claude/GitHub/Vercel… focus).
  - `FocusBreakdown` (focus % = non-distracting / total), `DistractionMonitor` (continuous seconds over threshold).
  - `DomainNames`: URL → domain, friendly names ("x.com" → "X (Twitter)", "vercel.com" → "Vercel").
  - `Browser`: AppleScript for Safari / Chrome / Arc / Brave / Edge / Chromium / Vivaldi.
  - `TaskList`, `RoundRecord`, `StatsCalculator` (today, 7-day series, streak), `AppSettings` (tolerant decoding),
    `JSONStore` (atomic writes; unreadable files are moved aside, never overwritten).
- **Focus.app** (SwiftUI + AppKit, macOS 14+)
  - Floating pill: non-activating `NSPanel` at status-bar level, all Spaces + full screen. Phase glyph with progress ring,
    monospaced countdown, round dots (●●▬•), pause/play, chevron. Turns orange and pulses after N seconds on a
    distracting app, optionally showing the app/site name.
  - Expanded card (480pt, radius 28, vibrancy, hairline border): "🍅 Focus · Round 3 of 4" chip + gear, current task,
    big "24" + dim ":49" timer with numeric transitions, skip / pause / Stop controls (Start button when idle),
    "2 of 4 done · Break at 13:50", segmented progress bar, sliding tab bar.
    - **Session**: "NN% focused · today" card with meter and focused/distracted legend, apps & sites for this session
      with category dot, real app icon (site monogram + browser badge for domains), minutes and %, live indicator.
    - **Tasks**: add (Return), check off, drag to reorder, double-click to rename, "Focus on this" to attach to the
      round, 🍅 count per task, clear completed.
    - **Stats**: focus today, rounds, focus %, streak; 7-day bar chart (Swift Charts, hover to inspect a day); top apps today.
    - **History**: rounds grouped by day with task, time range, top app icons, focus %, duration; right-click to delete.
  - Tracking: frontmost app sampled every second during running focus rounds; idle > 2 min counts as Away (not attributed);
    optional browser domains via NSAppleScript on a background queue (handles denied permission).
  - Notifications + soft system sounds at transitions; banners show even while the panel is focused.
  - Settings window: durations, rounds, auto-start, sounds (with preview), notifications, pill on/off + position,
    hotkey preset, launch at login (SMAppService), tracking toggles, distraction/idle thresholds, app & site
    categories (add site, add running/recent app, choose from /Applications), data folder, reset.
  - Menu bar extra with live timer and controls. LSUIElement (no Dock icon).
  - Session state saved every 15s and on every change. A relaunch resumes the running timer; stale sessions
    (more than 10 min past the deadline) are recorded and parked instead of auto-running.
  - Data: `~/Library/Application Support/Focus/{settings,tasks,history,session}.json`.
  - `scripts/make-app.sh` (Info.plist, icon, signing, install to ~/Applications), `scripts/run.sh`, generated app icon.

## Left / ideas
- Compile on a Mac and fix whatever the Linux-side review missed.
- If the menu bar timer text doesn't show, or Settings doesn't take focus from the gear, see Known risks.
- Optional: favicons for sites (needs network, so skipped), custom hotkey recorder (presets for now),
  notification actions (Start break / Skip from the banner).

## Known risks
- **Not compiled on macOS yet** (see above).
- NSAppleScript runs on a dedicated background serial queue. That works in practice, but Apple only documents
  NSAppleScript as main-thread-safe. If browser tracking misbehaves, that's the first suspect.
- With `level = .statusBar` the pill floats over most windows, including full-screen apps. If that's too much,
  change `FloatingPanel.level` to `.floating`.
- Hotkey presets can clash with other apps (⌥Space is common). Settings shows a warning if registration fails.
- Possible Swift 5-mode warnings (not errors): main-actor initializers, method references passed as SwiftUI
  actions, `NSApp.activate(ignoringOtherApps:)` deprecation (used on purpose so the gear button reliably
  brings Settings forward from the non-activating panel).
