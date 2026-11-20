#!/bin/bash
# over-the-shoulder installer: builds the app on this Mac, installs it in /Applications, and connects
# the AI apps you have (Claude Code, Claude desktop app, Cursor, Codex). Safe to run again.
#   ./install.sh          asks before touching each AI app's settings
#   ./install.sh --yes    connects every AI app it finds without asking
set -euo pipefail
cd "$(dirname "$0")"
YES=0; [ "${1:-}" = "--yes" ] && YES=1
BRIDGE="/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp"
NAME="over-the-shoulder"
bold() { printf '\n\033[1m%s\033[0m\n' "$*"; }
ask() {  # ask "question" → 0 for yes
  [ $YES = 1 ] && return 0
  read -r -p "$1 [Y/n] " a </dev/tty 2>/dev/null || { echo "$1 → skipped (no terminal to ask; use --yes)"; return 1; }
  [ -z "$a" ] || [ "$a" = y ] || [ "$a" = Y ]
}

bold "1/5  Checking this Mac"
VER=$(sw_vers -productVersion); MAJOR=${VER%%.*}
[ "$MAJOR" -ge 14 ] || { echo "macOS 14 (Sonoma) or newer is needed; this Mac has $VER."; exit 1; }
echo "macOS $VER, $(uname -m) — OK"

bold "2/5  Apple's developer tools (free)"
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "They're missing. A macOS window will open — click Install, wait for it to finish, then run ./install.sh again."
  xcode-select --install 2>/dev/null || true
  exit 0
fi
echo "$(swift --version 2>/dev/null | head -1)"

bold "3/5  Building the app (first time: a few minutes)"
./scripts/make-identity.sh
echo "If macOS asks for your login password for \"codesign\": type it and click Always Allow (one time)."
osascript -e 'tell application "OverTheShoulder" to quit' >/dev/null 2>&1 || true
./scripts/build-app.sh
echo "Installed /Applications/OverTheShoulder.app"

bold "4/5  Permissions (two switches)"
open /Applications/OverTheShoulder.app --args --request
cat <<'TXT'
OverTheShoulder is open (◎ in the menu bar) and asked for two permissions. In System Settings → Privacy & Security:
  • Screen & System Audio Recording → turn on OverTheShoulder   (so it can see where you are)
  • Accessibility                   → turn on OverTheShoulder   (so it can find buttons and notice clicks)
If it isn't listed, click + and choose /Applications/OverTheShoulder.app. If macOS offers to reopen it, say yes.
The menu-bar icon turns green when everything is ready.
TXT

bold "5/5  Connecting your AI apps"
connected=()

if command -v claude >/dev/null 2>&1; then
  if ask "Connect Claude Code (terminal and the Claude desktop app's Code tab)?"; then
    claude mcp remove "$NAME" -s user >/dev/null 2>&1 || true
    claude mcp add -s user "$NAME" -- "$BRIDGE" >/dev/null && connected+=("Claude Code")
  fi
fi

merge_json() {  # merge_json <file> → adds/updates mcpServers["over-the-shoulder"], keeps everything else, backs up first
  python3 - "$1" "$BRIDGE" "$NAME" <<'PY'
import json, os, shutil, sys
path, bridge, name = sys.argv[1:4]
os.makedirs(os.path.dirname(path), exist_ok=True)
data = {}
if os.path.exists(path):
    shutil.copy2(path, path + ".bak-ots")
    with open(path) as f:
        text = f.read().strip()
    data = json.loads(text) if text else {}
data.setdefault("mcpServers", {})[name] = {"command": bridge}
with open(path, "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
}

CLAUDE_DESKTOP="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
if [ -d /Applications/Claude.app ] || [ -d "$HOME/Library/Application Support/Claude" ]; then
  if ask "Connect the Claude desktop app (chat)?"; then
    merge_json "$CLAUDE_DESKTOP" && connected+=("Claude desktop app (quit and reopen it)")
  fi
fi

if [ -d "$HOME/.cursor" ] || [ -d /Applications/Cursor.app ]; then
  if ask "Connect Cursor?"; then merge_json "$HOME/.cursor/mcp.json" && connected+=("Cursor (reload it)"); fi
fi

CODEX="${CODEX_HOME:-$HOME/.codex}/config.toml"
if command -v codex >/dev/null 2>&1 || [ -d "${CODEX_HOME:-$HOME/.codex}" ]; then
  if ask "Connect Codex?"; then
    mkdir -p "$(dirname "$CODEX")"; touch "$CODEX"
    if ! grep -q "^\[mcp_servers\.\"\?$NAME\"\?\]" "$CODEX"; then
      cp "$CODEX" "$CODEX.bak-ots"
      # startup_timeout_sec: the bridge may open the app first (a couple of seconds).
      printf '\n[mcp_servers."%s"]\ncommand = "%s"\nstartup_timeout_sec = 30\n' "$NAME" "$BRIDGE" >> "$CODEX"
    fi
    connected+=("Codex")
  fi
fi

bold "Done"
if [ ${#connected[@]} -gt 0 ]; then printf 'Connected: %s\n' "${connected[@]}"; else echo "No AI apps connected yet."; fi
cat <<TXT

Any other AI app: add a local (stdio) MCP tool named "$NAME" with this command:
  $BRIDGE

Try it — in your AI app, say:
  use over-the-shoulder to guide me through <whatever you need to do>

Your AI will ask permission the first time it uses the tools ("Allow always" saves clicks).
More help: README.md.  Remove everything: ./uninstall.sh
TXT
