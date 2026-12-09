#!/bin/bash
# Builds build/TattleBar.app from the command line. No Xcode project needed:
# the Command Line Tools (xcode-select --install) are enough.
#
#   ./scripts/build-app.sh          build, assemble, ad-hoc sign
#   ./scripts/build-app.sh --open   same, then launch the app
#
# The app is signed ad hoc ("-"). That runs on the Mac that built it.
# It is not notarized, so a copy downloaded on another Mac will be stopped by Gatekeeper.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.1.0"
APP="build/TattleBar.app"
BUNDLE_ID="io.github.techwithtk.TattleBar"

echo "==> swift build -c release"
swift build -c release --product TattleBar 2>&1 | grep -v "search path" || true
swift build -c release --product tattle 2>&1 | grep -v "search path" || true
BIN="$(swift build -c release --show-bin-path)"
[ -x "$BIN/TattleBar" ] || { echo "build failed: $BIN/TattleBar missing" >&2; exit 1; }
[ -x "$BIN/tattle" ] || { echo "build failed: $BIN/tattle missing" >&2; exit 1; }

echo "==> assemble $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/TattleBar" "$APP/Contents/MacOS/TattleBar"
cp "$BIN/tattle" "$APP/Contents/MacOS/tattle"
cp data/known-hosts.json "$APP/Contents/Resources/known-hosts.json"
cp LICENSE "$APP/Contents/Resources/LICENSE"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>TattleBar</string>
    <key>CFBundleDisplayName</key><string>TattleBar</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>TattleBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>MIT License. Copyright (c) 2026 Taufique Khan.</string>
</dict>
</plist>
PLIST

echo "==> ad-hoc sign"
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/tattle"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "==> done"
echo "app:     $PWD/$APP"
echo "command: $PWD/$APP/Contents/MacOS/tattle run claude"

if [ "${1:-}" = "--open" ]; then
  open "$APP"
fi
