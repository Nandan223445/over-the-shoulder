#!/bin/bash
# Tests scripts/agent-config.py against temp files (never your real settings).
set -uo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
CFG=scripts/agent-config.py; B=/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp
fail=0; ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }

# JSON (Claude desktop app, Cursor)
printf '{"mcpServers":{"other":{"command":"x"}},"theme":"dark"}' > "$T/a.json"
python3 $CFG json-add "$T/a.json" over-the-shoulder "$B"
ok "json-add keeps other servers and keys" "python3 -c \"import json;d=json.load(open('$T/a.json'));assert d['theme']=='dark' and 'other' in d['mcpServers'] and d['mcpServers']['over-the-shoulder']['command']=='$B'\""
ok "json-add makes a first backup" "[ -f '$T/a.json.bak-ots' ]"
cp "$T/a.json" "$T/a1"; python3 $CFG json-add "$T/a.json" over-the-shoulder "$B"
ok "json-add is idempotent" "cmp -s '$T/a.json' '$T/a1'"
ok "backup is never overwritten" "grep -q dark '$T/a.json.bak-ots' && ! grep -q over-the-shoulder '$T/a.json.bak-ots'"
python3 $CFG json-remove "$T/a.json" over-the-shoulder
ok "json-remove removes only ours" "python3 -c \"import json;d=json.load(open('$T/a.json'));assert 'over-the-shoulder' not in d['mcpServers'] and 'other' in d['mcpServers']\""
python3 $CFG json-add "$T/new/b.json" over-the-shoulder "$B"
ok "json-add creates a missing file" "[ -f '$T/new/b.json' ]"
printf '{ // comment\n "mcpServers": {} }' > "$T/c.json"; cp "$T/c.json" "$T/c0"
python3 $CFG json-add "$T/c.json" over-the-shoulder "$B" 2>/dev/null; rc=$?
ok "JSON with comments is left untouched (exit 2)" "[ $rc = 2 ] && cmp -s '$T/c.json' '$T/c0'"
printf '{"mcpServers":null}' > "$T/d.json"; python3 $CFG json-add "$T/d.json" over-the-shoulder "$B"
ok "mcpServers null is handled" "grep -q over-the-shoulder '$T/d.json'"

# TOML (Codex)
cat > "$T/c.toml" <<'TOML'
model = "o3"

[mcp_servers.'over-the-shoulder']
command = "old"
args = ["--a", "[b]"]

[mcp_servers.over-the-shoulder.env]
TOKEN = "stale"

[mcp_servers.other]
command = "keep-me"
TOML
python3 $CFG toml-add "$T/c.toml" over-the-shoulder "$B"
ok "toml-add replaces any old entry (any quoting, sub-tables, arrays)" "[ \$(grep -c 'mcp_servers.*over-the-shoulder' '$T/c.toml') = 1 ] && ! grep -q stale '$T/c.toml' && ! grep -q '\"old\"' '$T/c.toml'"
ok "toml-add keeps other tables and settings" "grep -q 'command = \"keep-me\"' '$T/c.toml' && grep -q 'model = \"o3\"' '$T/c.toml'"
cp "$T/c.toml" "$T/c1"; python3 $CFG toml-add "$T/c.toml" over-the-shoulder "$B"
ok "toml-add is idempotent" "cmp -s '$T/c.toml' '$T/c1'"
python3 $CFG toml-remove "$T/c.toml" over-the-shoulder
ok "toml-remove leaves only the others" "! grep -q over-the-shoulder '$T/c.toml' && grep -q keep-me '$T/c.toml'"

[ $fail = 0 ] && echo "test-agent-config: all passed" || { echo "test-agent-config: FAILED"; exit 1; }
