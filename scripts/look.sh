#!/bin/bash
# Debug helper: runs start_guide → look → end_guide against the running app and saves
# look.jpg + look.json into the given directory. Never prints the token.
set -euo pipefail
OUT="${1:?usage: look.sh <out-dir>}"; mkdir -p "$OUT"
URL="http://127.0.0.1:${PORT:-47823}/mcp"
AUTH="Authorization: Bearer $(cat "$HOME/Library/Application Support/OverTheShoulder/token")"
J="Content-Type: application/json"
SID=$(curl -s -D - -o /dev/null -X POST -H "$J" -H "$AUTH" -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' "$URL" | tr -d '\r' | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')
rpc() { curl -s -X POST -H "$J" -H "$AUTH" -H "Mcp-Session-Id: $SID" -d "$1" "$URL"; }
rpc '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"start_guide","arguments":{"goal":"debug look"}}}' >/dev/null
rpc '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"look","arguments":{}}}' > "$OUT/raw.json"
rpc '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"end_guide","arguments":{}}}' >/dev/null
curl -s -o /dev/null -X DELETE -H "$AUTH" -H "Mcp-Session-Id: $SID" "$URL"
python3 - "$OUT" <<'PY'
import base64, json, sys
out = sys.argv[1]
r = json.load(open(f"{out}/raw.json"))["result"]
for c in r["content"]:
    if c["type"] == "image": open(f"{out}/look.jpg", "wb").write(base64.b64decode(c["data"]))
p = r["structuredContent"]; json.dump(p, open(f"{out}/look.json", "w"), indent=1)
print("front_app:", p.get("front_app"), "| size:", p.get("width"), "x", p.get("height"), "| texts:", len(p.get("texts", [])), "| controls:", len(p.get("controls", [])), "| error:", p.get("error"))
PY
rm -f "$OUT/raw.json"
