# Focus

A native macOS focus timer that watches what you actually do during a round. It lives in the menu bar
(or as a floating Liquid Glass pill you can drag anywhere). If you drift to X, YouTube or Reddit
mid-round, the pill turns amber, then a callout drops down, then it shakes.

- **Pomodoro rounds** with tasks: focus on one thing, or up to three at once.
- **Per-app and per-site tracking**: see where each round really went, with a focus score.
- **Tasks** with time tracked per task, **Stats** with arrows to browse weeks, and every round in **Settings › History**.
- **Friends**: see who else is focusing right now, with their photos on your pill, and send a one-tap
  cheer (👏 🔥 💪 🎉). Only your status, focus time and score are shared. App names, sites and tasks never
  leave your Mac.
- **End-of-day card** you can copy as an image.
- **Full-screen breaks** that cover the screen with the countdown, so a break is a real break. Press Esc to hide one.
- **Timesheet export**: save every round as a CSV file (*Settings › Data › Export*).
- Keyboard-first: global hotkeys, `focus://` URL commands for Raycast and Shortcuts.

<p align="center">
  <img src="docs/screenshots/session.png" width="32%" alt="Session tab: focus score and time per app">
  <img src="docs/screenshots/friends.png" width="32%" alt="Friends tab: who is focusing right now">
  <img src="docs/screenshots/stats.png" width="32%" alt="Stats tab: today and this week">
</p>
<p align="center">
  <img src="docs/screenshots/tasks.png" width="32%" alt="Tasks tab with time tracked per task">
  <img src="docs/screenshots/history.png" width="32%" alt="History: every round with its apps and score">
</p>

<sub>Screenshots use demo data.</sub>

Swift package with a `FocusCore` library (timer engine, usage tracking, stats, persistence) and a
`Focus` AppKit/SwiftUI app. Builds with the Command Line Tools for Xcode 26 or newer.

## Build and run on your Mac

Needs macOS 15 or later (Liquid Glass shows on macOS 26+) and the **Command Line Tools for Xcode 26**
or newer. Full Xcode is not required. If you don't have them, run `xcode-select --install`.

```bash
git clone https://github.com/colehollander10-netizen/focus-app.git
cd focus-app
bash scripts/make-app.sh
```

That builds the app, signs it (your Apple Development certificate if you have one, otherwise ad-hoc),
installs it to `~/Applications/Focus.app`, and starts it. Focus has no Dock icon. Look for the floating
pill at the top of your screen: click it to open the panel, right-click it for quick controls, drag it
anywhere, or press ⌥Space from anywhere. You can switch to a menu bar icon in *Settings › General*.

Focus runs as a launch agent (`~/Library/LaunchAgents/com.colehollander.focus.plist`), so it opens at
login, comes back on its own if something kills it, and your round picks up where it was. Quit from the
pill's right-click menu to stop it. To remove the agent: `launchctl bootout gui/$(id -u)/com.colehollander.focus`
and delete the plist.

### Updates

If you installed Focus before version 1.1.0, run this once from your `focus-app` folder when your timer is idle.

```bash
git pull --ff-only && bash scripts/make-app.sh
```

Starting with 1.1.0, Focus checks GitHub Releases for updates and downloads them automatically.
[Sparkle](https://sparkle-project.org/) verifies the release feed and the download with the public key
built into Focus. Focus waits for a reset timer and closed panels before it restarts. If you quit
Focus yourself, Sparkle can install a pending update then. Your settings, history and tasks stay on your Mac.

Use **Settings → General → Updates** to turn off automatic updates or check manually. Updates replace
the installed app, leaving your source checkout alone. Turn them off if you run a customized build.
These releases have no Apple Developer ID or notarization. macOS may ask for permissions again or
block a downloaded copy. Use the source build above for the first install or to recover a blocked update.

See [Publishing Focus updates](docs/releases.md) for the release process.

## Using it

- Before a round, type what you're working on and press **Return** to start. **↑/↓** cycle through
  open tasks and recent rounds. Leave it empty to start without a task.
- Press **⌘/** in the panel to open **Settings → Shortcuts**. Assign optional global shortcuts there for the timer, five extra minutes, an early break, undo and presentation mode.
- In the panel, **⌘Return** starts, pauses or resumes. **⌘+** adds five minutes of focus, **⌘B** starts a break and **⌘T** edits the countdown. **⌘R** undoes a recent stop or returns to focus while the option is visible, including on the full-screen break.
- Press **⌘N** to add a task, **⌘1–4** to switch tabs, **⌘5** for History, **⌘,** for Settings and **Esc** to close. Outside text fields, **Space** controls the timer and **1–4** switch tabs.
- The task stays out of the menu bar. Hover the menu bar item or pill to see it.
- The Tasks tab is your backlog. Park things there for later.
- During a running or paused focus round, click **+5 min** under the timer as often as you need.
  **Break now** ends the round and starts your scheduled short or long break, even with automatic breaks off.
  You can also right-click the menu bar timer or floating pill for both actions.
- **Done for the day?** Click **End day** in the panel header, then click again to confirm (or right-click the menu bar item › End Day). It saves the
  round in progress, resets the timer, and shows today's totals.
- **On a call?** Pause the timer (Space) for a short one, or End Day/Stop for a long meeting. A call isn't
  focus work, and Focus can't tell a call from deep work in the same app.
- When a round ends, a recap card shows your focus %, top app and how many nudges you received,
  and asks whether you finished the task: **Done** checks it off, **Keep going** keeps it for the next round.
- Right-click any app or site in the Session tab to mark it Focus, Neutral or Distracting.
- Strict mode (Settings › Tracking) closes the distracting tab or hides the app if you ignore the callout.

### Small timer shortcuts

- For a single custom round, enter `45m`, `1h 15m`, or `until 3:30` beside the clock before starting. The next round uses your usual length. A bare time like 3:30 means the next 3:30 within 12 hours.
- In the last minute, the pill shows **+5 min** and a coffee cup for **Break now**. In menu bar mode, a small card offers the same choices. Hover over **+5 min** to preview the new break time.
- **Undo** is available for 10 seconds after Stop or Break now. After a round finishes on its own, you have 35 seconds to choose **5 more minutes of focus**. This continues the same round.
- With app tracking on, Focus asks whether to count five or more minutes of detected away time. Excluding it puts that time back on a running round and adjusts any affected history entries.
- The Session tab can offer yesterday’s unfinished task. The end-of-day card shows your longest round.

In **Settings → General → Reminders**, turn off the last-minute reminder or full-screen break suggestions, or opt into either of these features.

- **Eye rests** dim the screen for 20 seconds after 20 minutes of focus. Skip from the advance reminder or press Esc. Your focus timer keeps counting down.
- **Focus until my next meeting** requests Calendar access when you turn it on. Click the suggested time to end a round at the next busy event. Focus checks your calendars locally and does not save event details.

### Make Focus fit your day

- Double-click the countdown on the pill or in the panel to edit the time left. Enter minutes, a countdown like `12:30`, or an end time like `until 3:30`. Scrolling over the digits adjusts a minute at a time. Edits keep the elapsed time and pause state.
- Hover over the pill to see the task and finish time. Press **⌘K** in the open panel to switch between compact and regular size. To switch from any app, assign **⌃⌥K** to **Toggle compact pill** in Shortcuts. **Compact pill** hides controls until you hover or reach the final minute. Hold Option to click through the collapsed pill. Drag near a screen edge or center to snap. Focus remembers positions by display.
- Right-click the pill or menu bar timer and choose **Presentation Mode** before sharing. Use the display icon in the menu bar to exit. Automatic hiding covers mirrored displays and detected SharePlay windows. Other sharing apps can still show Focus.
- In **Settings → General**, choose a glass color, a full-screen break background, and a soundscape. The four soundscapes are synthesized locally and fade out when you pause or take a break. Choosing a photo saves a resized copy in Focus’s Application Support folder.
- **Quiet hours** silence audio, notifications and automatic reminders without stopping the timer. Equal start and end times mean all day. **Follow Mac Focus** depends on macOS granting access and sharing a Focus status.
- Set **Daily plan** to the number of rounds you want. It defaults to one set. After two weeks, Stats compares average round lengths by start time over the last 28 days. It requires at least two time windows with rounds on three different days each.

## Friends

The **Friends** tab shows friends who use Focus: their photo, whether they're focusing, distracted, on a
break or not focusing, their focus time today, and their focus score. Friends who are focusing also show as
small photos next to the timer in the menu bar and on the pill.

**Cheers:** hover a friend in the Friends tab and click 👏, 🔥, 💪 or 🎉. They see it on their pill (and as a
notification) within about 20 seconds. Cheers are emoji only, never text, and you can cheer each friend once
every 30 seconds.

What friends see of you: your name, your photo, that same status, your focus time today and your score.
App and site names, tasks and timers never leave your Mac. Set your photo in *Settings › Friends*: choose a
file, or paste your Slack photo link (in Slack, right-click your profile photo › Copy Image Address).

**How groups work:** a group is one friend code on one server. Whoever starts the group runs the server,
and everyone they invite uses it. The invite link carries the server address, so friends who join from a
link don't set anything up.

**Join a friend's group:** open the invite link they send you (`focus://join?code=…&server=…`) on your
Mac and click **Join**. Focus fills in the code and server. Add your name and photo in *Settings › Friends*.

**Start your own group:** deploy the server (below), then open *Settings › Friends*, turn on sharing,
enter your name and your server address, click **New** to make a friend code, and click **Copy Link**.
Send the link to your friends. Anyone with the code can join, so share it like a password. **Leave**
removes you from the group.

**The server** is a small Cloudflare Worker in `server/`. It runs on the free plan. It uses one Durable
Object per friend code, keeps only each member's latest status and a 160 px photo, and drops members who
have been silent for 7 days. Focus has no built-in server, so nothing is shared until you join or start a group.

```bash
cd server
npm install
npx wrangler login        # once
npx wrangler deploy       # prints https://focus-friends.<your-subdomain>.workers.dev
```

Test it locally with `npm run dev` in one terminal and `npm run e2e` in another.

## Automation

`focus://start`, `focus://pause`, `focus://toggle`, `focus://stop`, `focus://skip`, `focus://extend`, `focus://end-day`,
`focus://open?tab=stats`, `focus://close`, `focus://settings` (add `?pane=friends` for a specific page). Use them from Raycast, Shortcuts, or
`open -g "focus://start"` in a terminal.

- `focus://add?title=Reply%20to%20Sam` adds a task to the backlog. The timer does not change.
- `focus://start?task=Write%20spec` picks that open task (or creates it), then starts the round.
- `focus://pill?action=toggle` hides or shows the floating pill. Also `hide`, `show`, and `reset` (back to top center).

In floating-pill mode you can drag the pill anywhere. Focus saves the spot. If the pill is in the lower half of
the screen, the panel opens above it. Press ⌃⌥H (change it in Settings › General) to hide or show the pill.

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

## License

MIT. See `LICENSE`.
