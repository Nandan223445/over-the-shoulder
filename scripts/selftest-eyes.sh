#!/bin/bash
# Live check of the capture filter (T3). Opens TextEdit with a random phrase (never printed, so a
# visible terminal can't satisfy the check), treats TextEdit as a private app, and runs the app's
# --selftest-eyes. Needs Screen Recording granted to /Applications/OverTheShoulder.app.
set -euo pipefail
LOG="$HOME/Library/Logs/OverTheShoulder/selftest.txt"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
PHRASE="ZQ$(openssl rand -hex 4 | tr 'a-f0-9' 'KLMNPRSTVWXYHJBD')"
printf '{\\rtf1\\ansi{\\fonttbl\\f0 Helvetica;}\\f0\\fs120 %s}' "$PHRASE" > "$WORK/canary.rtf"
open -a TextEdit "$WORK/canary.rtf"; sleep 2
pkill -x OverTheShoulder || true; sleep 1; rm -f "$LOG"
open /Applications/OverTheShoulder.app --args --selftest-eyes --private-extra com.apple.TextEdit --private-canary "$PHRASE"
for _ in $(seq 60); do [ -s "$LOG" ] && break; sleep 1; done
osascript -e 'tell application "TextEdit" to close (every document whose name is "canary.rtf") saving no' >/dev/null 2>&1 || true
cat "$LOG"
open /Applications/OverTheShoulder.app  # the self-test run exits; bring the app back
grep -q 'self_control_found=true' "$LOG" && grep -q 'self_excluded=true' "$LOG" \
  && grep -q 'private_control_found=true' "$LOG" && grep -q 'private_hidden=true' "$LOG" \
  && echo "selftest-eyes: all passed" || { echo "selftest-eyes: FAILED"; exit 1; }
