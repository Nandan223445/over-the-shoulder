#!/bin/bash
# End-to-end checks for the ots-mcp stdio bridge (needs the installed app; opens it if closed).
set -uo pipefail
B=/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp
T=$(mktemp -d); trap 'rm -rf "$T"; [ -n "${SQUAT:-}" ] && kill "$SQUAT" 2>/dev/null' EXIT
fail=0; ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"0"}}}'
pgrep -x OverTheShoulder >/dev/null || { open -g /Applications/OverTheShoulder.app; sleep 3; }

# 1. Handshake + tools/list: exactly two replies, ids 1 and 2; the notification gets none.
printf '%s\n' "$INIT" '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | "$B" > "$T/out" 2>/dev/null
ok "two replies for two requests (none for the notification)" "[ \$(wc -l < '$T/out' | tr -d ' ') = 2 ]"
ok "replies carry ids 1 and 2 and the 5 tools" "python3 -c \"
import json; r=[json.loads(l) for l in open('$T/out')]; ids=sorted(x['id'] for x in r)
tools=[t['name'] for x in r if 'tools' in x.get('result',{}) for t in x['result']['tools']]
assert ids==[1,2] and tools[:5]==['start_guide','guide_step','wait','look','end_guide']\""

# 2. Quitting releases the guide: a guide started through a bridge is free once that bridge exits.
printf '%s\n' "$INIT" '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"start_guide","arguments":{"goal":"bridge e2e"}}}' | "$B" > "$T/g1" 2>/dev/null
printf '%s\n' "$INIT" '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"start_guide","arguments":{"goal":"bridge e2e 2"}}}' '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"end_guide","arguments":{}}}' | "$B" > "$T/g2" 2>/dev/null
ok "first bridge started a guide" "grep -q session_id '$T/g1'"
ok "after it quit, a new connection can start one" "grep -q '\"id\":2.*session_id' '$T/g2' || python3 -c \"
import json; r={json.loads(l)['id']:json.loads(l) for l in open('$T/g2')}; assert 'session_id' in r[2]['result']['structuredContent']\""

# 3. Another program on the port never receives the token.
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
python3 - "$PORT" "$T/seen" <<'PY' &
import http.server, sys
port, seen = int(sys.argv[1]), sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        open(seen, "a").write(repr(self.headers.get("Authorization")) + "\n")
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
        self.wfile.write(b'{"jsonrpc":"2.0","id":1,"result":{"injected":true}}')
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", port), H).serve_forever()
PY
SQUAT=$!; sleep 1
printf '%s\n' "$INIT" | OTS_PORT=$PORT "$B" > "$T/sq" 2>/dev/null
ok "impostor on the port: token never sent" "[ ! -s '$T/seen' ]"
ok "impostor's reply never reaches the AI; a clear error does" "grep -q 'Another program is using' '$T/sq' && ! grep -q injected '$T/sq'"

# 4. Nothing listening and nothing to open on that port: a clear error with the request's id.
FREE=$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')
printf '%s\n' "$INIT" | OTS_PORT=$FREE "$B" > "$T/closed" 2>/dev/null
ok "closed port: error reply carries id 1" "python3 -c \"import json; d=json.loads(open('$T/closed').readline()); assert d['id']==1 and 'not running' in d['error']['message']\""

[ $fail = 0 ] && echo "e2e-bridge: all passed" || { echo "e2e-bridge: FAILED"; exit 1; }
