#!/bin/bash
# over-the-shoulder installer: builds the app on this Mac, installs it in /Applications, and connects
# the AI apps you have (Claude Code, Claude desktop app, Cursor, Codex). Safe to run again to update.
#   ./install.sh          asks before touching each AI app's settings
#   ./install.sh --yes    connects every AI app it finds without asking
set -euo pipefail
cd "$(dirname "$0")"
YES=0; [ "${1:-}" = "--yes" ] && YES=1
BRIDGE="/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp"
NAME="over-the-shoulder"
SUPPORT="$HOME/Library/Application Support/OverTheShoulder"
bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ask() {  # ask "question" → 0 for yes. Without a terminal to ask, skip (use --yes).
  [ $YES = 1 ] && return 0
  local a
  if ! read -r -p "$1 [Y/n] " a </dev/tty 2>/dev/null; then echo "$1 → skipped (no terminal to ask; use --yes)"; return 1; fi
  [ -z "$a" ] || [ "$a" = y ] || [ "$a" = Y ]
}
quit_app() {  # by process name: never `tell application`, which opens a chooser when the app isn't installed
  pkill -x OverTheShoulder 2>/dev/null || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x OverTheShoulder >/dev/null || return 0; sleep 0.5; done
  pkill -9 -x OverTheShoulder 2>/dev/null || true
}

bold "1/5  Checking this Mac"
VER=$(sw_vers -productVersion); MAJOR=${VER%%.*}; MINOR=$(echo "$VER" | cut -d. -f2)
if [ "$MAJOR" -lt 14 ] || { [ "$MAJOR" = 14 ] && [ "${MINOR:-0}" -lt 5 ]; }; then
  echo "macOS 14.5 or newer is needed (this Mac has $VER). Update macOS in System Settings → General → Software Update."
  exit 1
fi
[ -w /Applications ] || { echo "This account can't install apps in /Applications. Use an administrator account."; exit 1; }
echo "macOS $VER, $(uname -m) — OK"

bold "2/5  Apple's developer tools (free)"
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "They're missing. A macOS window will open — click Install, wait for it to finish, then run ./install.sh again."
  xcode-select --install 2>/dev/null || true
  exit 0
fi
SWIFT=$(swift --version 2>/dev/null | sed -n 's/.*Swift version \([0-9][0-9]*\)\..*/\1/p' | head -1)
if [ -z "$SWIFT" ] || [ "$SWIFT" -lt 6 ]; then
  echo "Swift 6 or newer is needed (found: $(swift --version 2>/dev/null | head -1))."
  echo "Update the developer tools: System Settings → General → Software Update (\"Command Line Tools\"),"
  echo "or run: softwareupdate --list   then   softwareupdate --install \"<the Command Line Tools item>\""
  exit 1
fi
echo "$(swift --version 2>/dev/null | head -1)"

bold "3/5  Building the app (first time: a few minutes)"
./scripts/make-identity.sh
mkdir -p "$SUPPORT"; chmod 700 "$SUPPORT"
touch "$SUPPORT/installing"                         # tells connected AI apps not to reopen the old copy meanwhile
trap 'rm -f "$SUPPORT/installing"' EXIT
quit_app
echo "macOS will ask for your login password to sign the app: type it and click Allow (not Always Allow)."
./scripts/build-app.sh
quit_app                                           # in case something reopened the old copy during the build
rm -f "$SUPPORT/installing"
echo "Installed /Applications/OverTheShoulder.app"

bold "4/5  Permissions (two switches)"
open /Applications/OverTheShoulder.app --args --request
cat <<'TXT'
OverTheShoulder is open (◎ in the menu bar) and asked for two permissions. In System Settings → Privacy & Security:
  • Screen & System Audio Recording → turn on OverTheShoulder   (so it can see where you are)
  • Accessibility                   → turn on OverTheShoulder   (so it can find buttons and notice clicks)
If it isn't listed, click + and choose /Applications/OverTheShoulder.app. If macOS offers to reopen it, say yes.
The menu-bar icon turns green when everything is ready. (Updating keeps these switches on.)
TXT

bold "5/5  Connecting your AI apps"
connected=(); manual=()
CFG="python3 ./scripts/agent-config.py"

CLAUDE=$(command -v claude 2>/dev/null || true)
for c in "$HOME/.claude/local/claude" "$HOME/.local/bin/claude" /opt/homebrew/bin/claude /usr/local/bin/claude; do
  [ -z "$CLAUDE" ] && [ -x "$c" ] && CLAUDE="$c"
done
if [ -n "$CLAUDE" ]; then
  if ask "Connect Claude Code (terminal and the Claude desktop app's Code tab)?"; then
    "$CLAUDE" mcp remove "$NAME" -s user >/dev/null 2>&1 || true
    if "$CLAUDE" mcp add -s user "$NAME" -- "$BRIDGE" >/dev/null; then connected+=("Claude Code"); else manual+=("Claude Code"); fi
  fi
else
  echo "Claude Code not found (skip this if you don't use it)."
fi

if [ -d /Applications/Claude.app ] || [ -d "$HOME/Library/Application Support/Claude" ]; then
  if ask "Connect the Claude desktop app (chat)?"; then
    if $CFG json-add "$HOME/Library/Application Support/Claude/claude_desktop_config.json" "$NAME" "$BRIDGE"; then
      connected+=("Claude desktop app (quit and reopen it)"); else manual+=("Claude desktop app"); fi
  fi
fi

if [ -d "$HOME/.cursor" ] || [ -d /Applications/Cursor.app ]; then
  if ask "Connect Cursor?"; then
    if $CFG json-add "$HOME/.cursor/mcp.json" "$NAME" "$BRIDGE"; then connected+=("Cursor (reload it)"); else manual+=("Cursor"); fi
  fi
fi

CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"
if command -v codex >/dev/null 2>&1 || [ -d "$CODEX_HOME_DIR" ]; then
  if ask "Connect Codex?"; then
    if $CFG toml-add "$CODEX_HOME_DIR/config.toml" "$NAME" "$BRIDGE"; then connected+=("Codex"); else manual+=("Codex"); fi
  fi
fi

bold "Done"
if [ ${#connected[@]} -gt 0 ]; then for c in "${connected[@]}"; do echo "Connected: $c"; done; else echo "No AI apps connected yet."; fi
if [ ${#manual[@]} -gt 0 ]; then for c in "${manual[@]}"; do echo "Couldn't set up $c automatically — see README.md → Connecting AI apps."; done; fi
cat <<TXT

Any other AI app: add a local (stdio) MCP tool named "$NAME" with this command:
  $BRIDGE

Try it — in your AI app, say:
  use over-the-shoulder to guide me through <whatever you need to do>

Your AI asks permission the first time it uses each tool ("Allow always" saves clicks).
Settings files it changed were backed up once as *.bak-ots. Update later: git pull && ./install.sh
More help: README.md.  Remove everything: ./uninstall.sh
TXT
