#!/bin/bash
# Builds the e2e fixture apps (GuideDemo, PrivateStub) as real .app bundles with their own bundle ids.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=.build/fixtures; mkdir -p "$OUT"
for NAME in GuideDemo PrivateStub; do
  swift build -c release --product "$NAME" >/dev/null
  ID="dev.overtheshoulder.$(echo "$NAME" | tr '[:upper:]' '[:lower:]')"
  APP="$OUT/$NAME.app"; rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
  cp "$(swift build -c release --show-bin-path)/$NAME" "$APP/Contents/MacOS/$NAME"
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
  codesign --force --sign - "$APP" 2>/dev/null
  echo "built: $APP ($ID)"
done
