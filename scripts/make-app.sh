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

echo "▸ Building ($APP_NAME, release)…"
swift build -c release --product "$APP_NAME"
BIN_DIR="$(swift build -c release --show-bin-path)"

VERSION="1.0"
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

echo "▸ Assembling ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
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
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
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
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  sleep 1
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
fi
rm -rf "$INSTALL_DIR/$APP_NAME.app"
cp -R "$APP" "$INSTALL_DIR/"
echo "✓ Installed $INSTALL_DIR/$APP_NAME.app"

if [[ "${1:-}" == "--open" ]]; then
  open "$INSTALL_DIR/$APP_NAME.app"
fi
