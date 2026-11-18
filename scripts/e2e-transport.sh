#!/bin/bash
# End-to-end checks against the running app's MCP endpoint (T2).
# Needs the app running. Reads the token from its 0600 file and never prints it.
set -uo pipefail
PORT="${PORT:-47823}"
URL="http://127.0.0.1:$PORT/mcp"
TOKEN="$(cat "$HOME/Library/Application Support/OverTheShoulder/token")"
AUTH="Authorization: Bearer $TOKEN"
JSON="Content-Type: application/json"
fail=0

expect() {  # expect <want-status> <label> <curl args...>
    local want="$1" label="$2"; shift 2
    local got
    got=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$@")
    if [ "$got" = "$want" ]; then echo "ok   $want $label"; else echo "FAIL $label: want $want, got $got"; fail=1; fi
}

expect 401 "no token"            -X POST -H "$JSON" -d '{}' "$URL"
expect 401 "wrong token"         -X POST -H "$JSON" -H "Authorization: Bearer nope" -d '{}' "$URL"
expect 403 "foreign Origin"      -X POST -H "$JSON" -H "$AUTH" -H "Origin: https://evil.example" -d '{}' "$URL"
expect 403 "foreign Host"        -X POST -H "$JSON" -H "$AUTH" -H "Host: evil.example:$PORT" -d '{}' "$URL"
expect 405 "GET (no SSE)"        -H "$AUTH" "$URL"
expect 404 "other path"          -X POST -H "$JSON" -H "$AUTH" -d '{}' "http://127.0.0.1:$PORT/x"
expect 411 "chunked body"        -X POST -H "$JSON" -H "$AUTH" -H "Transfer-Encoding: chunked" -d '{}' "$URL"
expect 417 "Expect: 100-continue" -X POST -H "$JSON" -H "$AUTH" -H "Expect: 100-continue" -d '{}' "$URL"
head -c 1100000 /dev/zero | tr '\0' 'a' > "${TMPDIR:-/tmp}/ots-big.json"
expect 413 "body over 1 MB"      -X POST -H "$JSON" -H "$AUTH" -H "Expect:" --data-binary @"${TMPDIR:-/tmp}/ots-big.json" "$URL"
rm -f "${TMPDIR:-/tmp}/ots-big.json"

# initialize → session id
HDRS=$(curl -s -D - -o /dev/null --max-time 5 -X POST -H "$JSON" -H "$AUTH" \
    -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"e2e","version":"0"}}}' "$URL")
SID=$(printf '%s' "$HDRS" | tr -d '\r' | awk -F': ' 'tolower($1)=="mcp-session-id"{print $2}')
if [ -n "$SID" ]; then echo "ok   initialize gave a session id"; else echo "FAIL initialize: no session id"; fail=1; fi
S="Mcp-Session-Id: $SID"

expect 202 "notification"        -X POST -H "$JSON" -H "$AUTH" -H "$S" -d '{"jsonrpc":"2.0","method":"notifications/initialized"}' "$URL"
expect 404 "unknown session"     -X POST -H "$JSON" -H "$AUTH" -H "Mcp-Session-Id: nope" -d '{"jsonrpc":"2.0","id":2,"method":"ping"}' "$URL"

NAMES=$(curl -s --max-time 5 -X POST -H "$JSON" -H "$AUTH" -H "$S" -d '{"jsonrpc":"2.0","id":3,"method":"tools/list"}' "$URL" \
    | python3 -c 'import sys,json; print(",".join(t["name"] for t in json.load(sys.stdin)["result"]["tools"]))')
case "$NAMES" in start_guide,guide_step,wait,look,end_guide*) echo "ok   tools: $NAMES";; *) echo "FAIL tools: $NAMES"; fail=1;; esac

call() { curl -s --max-time 5 -X POST -H "$JSON" -H "$AUTH" -H "$S" -d "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"tools/call\",\"params\":{\"name\":\"$2\",\"arguments\":$3}}" "$URL" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["result"]["content"][0]["text"])'; }
OUT=$(call 4 look '{}');                      case "$OUT" in *no_session*) echo "ok   look before start_guide → no_session";; *) echo "FAIL look: $OUT"; fail=1;; esac
OUT=$(call 5 start_guide '{"goal":"e2e"}');   case "$OUT" in *session_id*) echo "ok   start_guide";; *) echo "FAIL start_guide: $OUT"; fail=1;; esac
OUT=$(call 6 start_guide '{"goal":"again"}'); case "$OUT" in *session_active*) echo "ok   second start_guide → session_active";; *) echo "FAIL: $OUT"; fail=1;; esac
OUT=$(call 7 end_guide '{}');                 case "$OUT" in *ended*) echo "ok   end_guide";; *) echo "FAIL end_guide: $OUT"; fail=1;; esac

# A call cut off by the client is logged as cancelled (closed connection = cancel).
if [ "${SPIKE:-0}" = 1 ]; then
    curl -s -o /dev/null --max-time 2 -X POST -H "$JSON" -H "$AUTH" -H "$S" \
        -d '{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"spike_block","arguments":{"seconds":30}}}' "$URL"
    sleep 1
    if tail -5 "$HOME/Library/Logs/OverTheShoulder/run.jsonl" | grep -q '"cancelled":"connection_closed"'; then
        echo "ok   closed connection cancels the call"; else echo "FAIL closed connection not seen as cancel"; fail=1; fi
fi

expect 200 "DELETE session"      -X DELETE -H "$AUTH" -H "$S" "$URL"
expect 404 "deleted session"     -X POST -H "$JSON" -H "$AUTH" -H "$S" -d '{"jsonrpc":"2.0","id":9,"method":"ping"}' "$URL"

[ $fail = 0 ] && echo "e2e-transport: all passed" || { echo "e2e-transport: FAILED"; exit 1; }
