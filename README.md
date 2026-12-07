# Focus: personal macOS focus timer

A native macOS focus/Pomodoro app: a floating pill at the top of the screen that expands into a
panel with Session, Tasks, Stats and History tabs. Swift package with a `FocusCore` library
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
opens it. Focus is a menu-bar / floating-panel app, so it has no Dock icon; look for the pill at
the top-center of the screen and the Focus icon in the menu bar.

Other commands:

- `bash scripts/make-app.sh`: build and install without launching
- `NO_INSTALL=1 bash scripts/make-app.sh`: leave the app in `./build/Focus.app` only
- `scripts/run.sh --dev`: quick `swift run` without an app bundle (no notifications or login item)
- `swift test`: FocusCore unit tests (XCTest ships with full Xcode, not the Command Line Tools)

## Permissions on first run

1. **Notifications**: macOS asks on first launch. Allow it for the end-of-round banners.
2. **Automation (browsers)**: only if you turn on *Settings › Tracking › Track website domains*.
   With ad-hoc signing, macOS may ask again after each rebuild.
3. **Login Items**: only if you turn on *Settings › General › Launch at login*.

## Notes for developers

- With the macOS 27 SDK, SwiftUI's `@State` is a compiler macro whose plugin (`SwiftUIMacros`)
  ships only with full Xcode. To build with the Command Line Tools alone, the views use the
  original `State` property-wrapper struct directly (see `Sources/Focus/CLTStateCompat.swift`).
  It is the same storage SwiftUI uses for `@State`, so behavior is unchanged.
- `make-app.sh` uses bash 3.2 (the macOS default); variables followed by non-ASCII characters in
  strings must be written as `${VAR}`.
- More detail: `STATUS.md` (status, usage) and `BRIEF.md` (original spec).
