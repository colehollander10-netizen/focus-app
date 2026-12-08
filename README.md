# Focus: personal macOS focus timer

A native macOS focus/Pomodoro app that lives in the menu bar. During a session the menu bar item is a
small dark pill (ring · countdown · round dots). Click it for a drop-down panel with Session, Tasks,
Stats and History tabs. If you drift to a distracting app or site (X, YouTube, Reddit…) during a
focus round, the pill turns orange, then a callout drops down, then it turns red and shakes. Swift package with a `FocusCore` library
(timer engine, usage tracking, stats, persistence) and a `Focus` AppKit/SwiftUI app.

## Build and run on your Mac

Needs only the **Xcode Command Line Tools** (full Xcode is not required). If you don't have them,
run `xcode-select --install`.

```bash
git clone https://github.com/colehollander10-netizen/focus-app.git
cd focus-app
bash scripts/make-app.sh --open
```

That builds the release binary, wraps it into `Focus.app`, signs it (your Apple Development
certificate if you have one, otherwise ad-hoc), installs it to `~/Applications/Focus.app`, and
starts it as a launch agent (`~/Library/LaunchAgents/com.colehollander.focus.plist`): Focus opens at
login and comes back on its own if something kills it, and your round picks up where it was. Quit from
the menu to stop it. To remove the agent: `launchctl bootout gui/$(id -u)/com.colehollander.focus` and
delete the plist. Focus has no Dock icon; look for the ring icon in the menu bar. Click it to open the panel,
right-click for quick controls, or press ⌥Space from anywhere.

## Using it

- Before a round, type what you're working on and press **Return** to start. **↑/↓** cycle through
  open tasks and recent rounds. Leave it empty to start without a task.
- In the panel: **Space** pause/resume, **Esc** close, **1–4** switch tabs, **⌘,** settings.
- The task stays out of the menu bar. Hover the menu bar item or pill to see it.
- The Tasks tab is your backlog. Park things there for later.
- **+5** adds five minutes to the current round when you're in flow.
- **Done for the day?** Click **End day** in the panel header, then click again to confirm (or right-click the menu bar item › End Day). It saves the
  round in progress, resets the timer, and shows today's totals.
- **On a call?** Pause the timer (Space) for a short one, or End Day/Stop for a long meeting. A call isn't
  focus work, and Focus can't tell a call from deep work in the same app.
- When a round ends, a recap card shows your focus %, top app and how often you got called out,
  and asks whether you finished the task: **Done** checks it off, **Keep going** keeps it for the next round.
- Right-click any app or site in the Session tab to mark it Focus, Neutral or Distracting.
- Strict mode (Settings › Tracking) closes the distracting tab or hides the app if you ignore the callout.

## Automation

`focus://start`, `focus://pause`, `focus://toggle`, `focus://stop`, `focus://skip`, `focus://extend`, `focus://end-day`,
`focus://open?tab=stats`, `focus://close`, `focus://settings`. Use them from Raycast, Shortcuts, or
`open -g "focus://start"` in a terminal.

- `focus://add?title=Reply%20to%20Sam` adds a task to the backlog. The timer does not change.
- `focus://start?task=Write%20spec` picks that open task (or creates it), then starts the round.

Other commands:

- `bash scripts/make-app.sh`: build and install without launching
- `NO_INSTALL=1 bash scripts/make-app.sh`: leave the app in `./build/Focus.app` only
- `scripts/run.sh --dev`: quick `swift run` without an app bundle (no notifications or login item)
- `swift test`: FocusCore unit tests (XCTest ships with full Xcode, not the Command Line Tools)

## Your data

History, tasks and settings are JSON files in `~/Library/Application Support/Focus`, outside the app, so
rebuilding or updating Focus never touches them. `make-app.sh` also copies them to `Focus/Backups/<date>`
before each install and keeps the newest 10 copies. To restore one, quit Focus and copy its files back.

## Permissions on first run

1. **Notifications**: macOS asks on first launch. Allow it for the end-of-round banners.
2. **Automation (browsers)**: macOS asks once per browser (Dia, Chrome, Safari, Arc…) the first time
   you use it during a focus round. Allow it so Focus can see which site you're on. With ad-hoc
   signing, macOS may ask again after each rebuild.
3. **Login Items**: only if you turn on *Settings › General › Launch at login*.

## Notes for developers

- With the macOS 27 SDK, SwiftUI's `@State` is a compiler macro whose plugin (`SwiftUIMacros`)
  ships only with full Xcode. To build with the Command Line Tools alone, the views use the
  original `State` property-wrapper struct directly (see `Sources/Focus/CLTStateCompat.swift`).
  It is the same storage SwiftUI uses for `@State`, so behavior is unchanged.
- `make-app.sh` uses bash 3.2 (the macOS default); variables followed by non-ASCII characters in
  strings must be written as `${VAR}`.
- More detail: `STATUS.md` (status, usage) and `BRIEF.md` (original spec).
