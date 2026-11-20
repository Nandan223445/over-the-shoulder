#!/bin/bash
# Removes over-the-shoulder: the app, its token and logs, its entries in your AI apps' settings,
# and (if you say so) the local signing certificate. Leaves everything else untouched.
set -uo pipefail
cd "$(dirname "$0")"
NAME="over-the-shoulder"
pkill -x OverTheShoulder 2>/dev/null   # by process name: never opens a "Where is…?" chooser
rm -rf /Applications/OverTheShoulder.app "$HOME/Library/Application Support/OverTheShoulder" "$HOME/Library/Logs/OverTheShoulder"
CLAUDE=$(command -v claude 2>/dev/null || true)
for c in "$HOME/.claude/local/claude" "$HOME/.local/bin/claude"; do [ -z "$CLAUDE" ] && [ -x "$c" ] && CLAUDE="$c"; done
[ -n "$CLAUDE" ] && "$CLAUDE" mcp remove "$NAME" -s user >/dev/null 2>&1
python3 ./scripts/agent-config.py json-remove "$HOME/Library/Application Support/Claude/claude_desktop_config.json" "$NAME"
python3 ./scripts/agent-config.py json-remove "$HOME/.cursor/mcp.json" "$NAME"
python3 ./scripts/agent-config.py toml-remove "${CODEX_HOME:-$HOME/.codex}/config.toml" "$NAME"
if read -r -p "Also remove the local signing certificate \"OverTheShoulder Local Signing\"? [y/N] " a </dev/tty 2>/dev/null; then
  { [ "$a" = y ] || [ "$a" = Y ]; } && security delete-identity -c "OverTheShoulder Local Signing" >/dev/null 2>&1
fi
echo "over-the-shoulder removed."
BAKS=$(ls "$HOME/Library/Application Support/Claude/"*.bak-ots "$HOME/.cursor/"*.bak-ots "${CODEX_HOME:-$HOME/.codex}/"*.bak-ots 2>/dev/null)
[ -n "$BAKS" ] && printf 'Backups of your AI apps'"'"' settings from install time were kept (delete them if you like):\n%s\n' "$BAKS"
echo "You can also turn off OverTheShoulder's switches in System Settings → Privacy & Security."
