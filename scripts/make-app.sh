#!/bin/bash
# Builds Focus in release mode, wraps it into Focus.app, signs it, and installs to ~/Applications.
#   scripts/make-app.sh            build + install
#   scripts/make-app.sh --open     build + install + launch
#   NO_INSTALL=1 scripts/make-app.sh   leave the app in ./build only
#   SIGN_IDENTITY="Apple Development: …" to choose a signing identity (default: first Apple Development cert, else ad-hoc)
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Focus"
BUNDLE_ID="com.colehollander.focus"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
INSTALL_DIR="$HOME/Applications"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "make-app.sh must run on macOS." >&2
  exit 1
fi

# Liquid Glass needs the macOS 26 SDK, which ships with Swift 6.2 (Command Line Tools 26) or newer.
SWIFT_VERSION="$( (swift --version 2>/dev/null || true) | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1 \2/p' | head -1)"
read -r SWIFT_MAJOR SWIFT_MINOR <<< "${SWIFT_VERSION:-0 0}"
if (( SWIFT_MAJOR < 6 || (SWIFT_MAJOR == 6 && SWIFT_MINOR < 2) )); then
  echo "Focus needs the Command Line Tools for Xcode 26 or newer (Swift 6.2+). Found: Swift ${SWIFT_MAJOR}.${SWIFT_MINOR}." >&2
  echo "Update them in System Settings › General › Software Update, or run: xcode-select --install" >&2
  exit 1
fi

echo "▸ Building ($APP_NAME, release)…"
opts=(-c release)
if [[ "${UNIVERSAL:-0}" == 1 ]]; then opts+=(--arch arm64 --arch x86_64); fi
swift build "${opts[@]}" --product "$APP_NAME" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
BIN_DIR="$(swift build "${opts[@]}" --show-bin-path)"

VERSION="$(cat Resources/Version.txt)"
[[ "$VERSION" =~ ^[1-9][0-9]*\.[0-9]{1,2}\.[0-9]{1,2}$ ]] || exit 1
BUILD_NUMBER="$(awk -F. '{print $1*10000 + $2*100 + $3}' Resources/Version.txt)"
PUBLIC_KEY="$(cat Resources/SparklePublicKey.txt)"
[[ "$PUBLIC_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || exit 1

echo "▸ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
mkdir -p "$APP/Contents/Frameworks"
SPARKLE=".build/artifacts/sparkle/Sparkle"
ditto "$SPARKLE/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$SPARKLE/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Copy any SwiftPM resource bundles (none today, but harmless).
find "$BIN_DIR" -maxdepth 1 -name "*.bundle" -exec cp -R {} "$APP/Contents/Resources/" \; 2>/dev/null || true

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>SUFeedURL</key><string>https://github.com/colehollander10-netizen/focus-app/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>
  <key>SURequireFeedBundleIdentifier</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUAutomaticallyUpdate</key><true/>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key><array><string>focus</string></array>
    </dict>
  </array>
  <key>NSFocusStatusUsageDescription</key><string>Silence reminders, overlays and audio while your Mac shares that Focus is active.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Focus checks when your next calendar event starts to offer a round that ends then. Event details stay on this Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Focus reads the active tab's address in your browser to show which sites you used during focus rounds. Only the domain is stored, on this Mac.</string>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 'Apple Development' | sed -E 's/.*"(.*)"/\1/' || true)"
fi
if [[ -n "$IDENTITY" ]]; then
  echo "▸ Signing with: $IDENTITY"
  codesign --force --timestamp=none --sign "$IDENTITY" "$APP"
else
  echo "▸ Signing ad-hoc (Automation permissions may need re-granting after each rebuild)"
  codesign --force --sign - "$APP"
fi

if [[ "${NO_INSTALL:-0}" == "1" ]]; then
  echo "✓ Built $APP"
  exit 0
fi

echo "▸ Installing to ${INSTALL_DIR}…"
mkdir -p "$INSTALL_DIR"
# Quit the normal way so the running round is saved, then wait for it to exit.
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in {1..20}; do pgrep -x "$APP_NAME" >/dev/null 2>&1 || break; sleep 0.25; done
fi

# Your history, tasks and settings live in Application Support, outside the app, so replacing the
# app never touches them. Still, copy them aside before each install, and keep the newest 10 copies.
DATA_DIR="$HOME/Library/Application Support/$APP_NAME"
if compgen -G "$DATA_DIR/*.json" >/dev/null; then
  BACKUP_DIR="$DATA_DIR/Backups/$(date +%Y-%m-%d_%H%M%S)"
  mkdir -p "$BACKUP_DIR"
  cp "$DATA_DIR"/*.json "$BACKUP_DIR/"
  ls -1d "$DATA_DIR"/Backups/*/ 2>/dev/null | sort -r | tail -n +11 | while IFS= read -r old; do rm -rf "$old"; done
  echo "▸ Backed up your data to ${BACKUP_DIR}"
fi
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$APP" "$INSTALL_DIR/"
echo "✓ Installed $INSTALL_DIR/$APP_NAME.app"
# Register the installed app with Launch Services so focus:// links (like a friend's invite) open it,
# and drop the build copy so it can't claim those links instead.
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$APP" >/dev/null 2>&1 || true
rm -rf "$APP"
"$LSREGISTER" -f "$INSTALL_DIR/$APP_NAME.app" >/dev/null 2>&1 || true

# Run Focus as a launchd agent so it belongs to your login session, not to whichever
# terminal or tool started it. Starts at login; restarts if it is killed or crashes;
# a normal Quit (exit 0) stays quit.
AGENT_LABEL="$BUNDLE_ID"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$AGENT_PLIST" <<AGENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$AGENT_LABEL</string>
  <key>ProgramArguments</key><array><string>$INSTALL_DIR/$APP_NAME.app/Contents/MacOS/$APP_NAME</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
AGENT
DOMAIN="gui/$(id -u)"
launchctl bootout "$DOMAIN/$AGENT_LABEL" >/dev/null 2>&1 || true
launchctl bootstrap "$DOMAIN" "$AGENT_PLIST"
launchctl kickstart "$DOMAIN/$AGENT_LABEL" >/dev/null 2>&1 || true
echo "✓ Running as launch agent $AGENT_LABEL"
