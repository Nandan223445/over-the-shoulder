#!/bin/bash
# Removes over-the-shoulder: the app, its token and logs, its entries in your AI apps' settings,
# and (if you say so) the local signing certificate. Leaves everything else untouched.
set -uo pipefail
NAME="over-the-shoulder"
osascript -e 'tell application "OverTheShoulder" to quit' >/dev/null 2>&1
rm -rf /Applications/OverTheShoulder.app "$HOME/Library/Application Support/OverTheShoulder" "$HOME/Library/Logs/OverTheShoulder"
command -v claude >/dev/null 2>&1 && claude mcp remove "$NAME" -s user >/dev/null 2>&1
for f in "$HOME/Library/Application Support/Claude/claude_desktop_config.json" "$HOME/.cursor/mcp.json"; do
  [ -f "$f" ] && python3 - "$f" "$NAME" <<'PY'
import json, sys
path, name = sys.argv[1:3]
with open(path) as fh:
    data = json.load(fh)
if data.get("mcpServers", {}).pop(name, None) is not None:
    with open(path, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
PY
done
CODEX="${CODEX_HOME:-$HOME/.codex}/config.toml"
if [ -f "$CODEX" ]; then
  python3 - "$CODEX" "$NAME" <<'PY'
import re, sys
path, name = sys.argv[1:3]
text = open(path).read()
new = re.sub(r'\n?\[mcp_servers\."?' + re.escape(name) + r'"?\][^\[]*', '\n', text)
if new != text:
    open(path, "w").write(new)
PY
fi
read -r -p "Also remove the local signing certificate \"OverTheShoulder Local Signing\"? [y/N] " a </dev/tty || a=n
[ "$a" = y ] || [ "$a" = Y ] && security delete-identity -c "OverTheShoulder Local Signing" >/dev/null 2>&1
echo "over-the-shoulder removed. (Turn off its leftover switches in System Settings → Privacy & Security if you like.)"
