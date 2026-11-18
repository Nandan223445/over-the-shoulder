#!/bin/bash
# T10 fixture (EO6): an ad-hoc-signed app inside a .dmg, served over local HTTP so the browser
# downloads it for real (quarantine attached), which makes macOS show the Gatekeeper block and
# the "Open Anyway" button in Privacy & Security. Leaves the server running; Ctrl-C to stop.
#   scripts/make-gatekeeper-fixture.sh      then open http://127.0.0.1:8765/ in Safari
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-fixtures.sh >/dev/null
WORK=.build/gatekeeper; rm -rf "$WORK"; mkdir -p "$WORK/stage" "$WORK/www"
APP="$WORK/stage/Hello Fixture.app"
cp -R .build/fixtures/GuideDemo.app "$APP"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier dev.overtheshoulder.hellofixture" -c "Set :CFBundleName Hello Fixture" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null           # ad-hoc: runs on arm64, but isn't notarized
ln -s /Applications "$WORK/stage/Applications"           # the usual drag-to-install layout
hdiutil create -quiet -volname "Hello Fixture" -srcfolder "$WORK/stage" -format UDZO "$WORK/www/HelloFixture.dmg"
cat > "$WORK/www/index.html" <<HTML
<!doctype html><meta charset="utf-8"><title>Hello Fixture</title>
<h1>Hello Fixture</h1><p>A harmless test app for over-the-shoulder.</p>
<p><a href="HelloFixture.dmg">Download Hello Fixture (.dmg)</a></p>
HTML
echo "Serving http://127.0.0.1:8765/  (Ctrl-C to stop). Uninstall afterwards: rm -rf '/Applications/Hello Fixture.app'"
cd "$WORK/www" && exec python3 -m http.server 8765 --bind 127.0.0.1
