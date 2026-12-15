#!/bin/bash
# Prepare a signed GitHub release locally. Publishing is a separate step.
set -euo pipefail
cd "$(dirname "$0")/.."
NO_INSTALL=1 UNIVERSAL=1 SIGN_IDENTITY=- bash scripts/make-app.sh
app=build/Focus.app
tools=.build/artifacts/sparkle/Sparkle/bin
account=com.colehollander.focus
version=$(cat Resources/Version.txt)
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$(cat Resources/SparklePublicKey.txt)" ]]; then
    echo "Missing or mismatched Focus update signing key." >&2
    exit 1
fi
lipo "$app/Contents/MacOS/Focus" -verify_arch arm64
lipo "$app/Contents/MacOS/Focus" -verify_arch x86_64
codesign --verify --strict --deep "$app"
out="dist/v$version"
mkdir -p "$out"
zip="Focus-$version.zip"
ditto -c -k --keepParent "$app" "$out/$zip"
signature=$("$tools/sign_update" --account "$account" -p "$out/$zip")
"$tools/sign_update" --account "$account" --verify "$out/$zip" "$signature"
cat > "$out/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Focus</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
      <title>Focus $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/colehollander10-netizen/focus-app/releases/download/v$version/$zip"
        length="$(stat -f %z "$out/$zip")" type="application/octet-stream" sparkle:edSignature="$signature" />
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" --account "$account" "$out/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$out/appcast.xml"
echo "Ready in $out"
