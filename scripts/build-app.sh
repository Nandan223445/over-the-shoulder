#!/bin/bash
# Builds OverTheShoulder.app with SwiftPM (no Xcode) and signs it with the stable local identity.
# The key is protected (review decision): macOS asks for your login password once per build — click Allow.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY="OverTheShoulder Local Signing"
DEST="${1:-/Applications}"
[ -w "$DEST" ] || { echo "Can't write to $DEST. Use an administrator account (or ask an admin to run ./install.sh)." >&2; exit 1; }
swift build -c release --product App
swift build -c release --product Bridge
APP="$DEST/OverTheShoulder.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers"
BIN="$(swift build -c release --show-bin-path)"
cp "$BIN/App" "$APP/Contents/MacOS/OverTheShoulder"
cp "$BIN/Bridge" "$APP/Contents/Helpers/ots-mcp"   # the stdio bridge agents launch
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.overtheshoulder.app</string>
  <key>CFBundleName</key><string>OverTheShoulder</string>
  <key>CFBundleExecutable</key><string>OverTheShoulder</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
# The bridge needs no permissions: ad-hoc is enough, and the app's signature seals it. One keychain prompt total.
codesign --force --sign - --identifier dev.overtheshoulder.bridge "$APP/Contents/Helpers/ots-mcp"
codesign --force --sign "$IDENTITY" --identifier dev.overtheshoulder.app "$APP"
codesign -dr - "$APP" 2>&1 | tail -1
echo "built: $APP"
