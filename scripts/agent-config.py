#!/usr/bin/env python3
"""Adds or removes over-the-shoulder in AI apps' MCP settings files (used by install.sh / uninstall.sh).

  agent-config.py json-add    <file> <name> <command>   Claude desktop app, Cursor ("mcpServers")
  agent-config.py json-remove <file> <name>
  agent-config.py toml-add    <file> <name> <command>   Codex (~/.codex/config.toml)
  agent-config.py toml-remove <file> <name>

Safe by design (review): everything else in the file is kept; the first backup (<file>.bak-ots) is never
overwritten; writes are atomic (temp file + rename); a file it can't understand (JSON with comments,
odd shapes) is left untouched and the exit code is 2 so the caller can print manual steps.
Only the Python 3.9 standard library (what macOS's command line tools ship) is used.
"""
import json
import os
import re
import shutil
import sys
import tempfile


def backup(path):
    if os.path.exists(path) and not os.path.exists(path + ".bak-ots"):
        shutil.copy2(path, path + ".bak-ots")


def write_atomic(path, text):
    d = os.path.dirname(path) or "."
    os.makedirs(d, exist_ok=True)
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".ots-")
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def load_json(path):
    if not os.path.exists(path):
        return {}
    text = open(path).read()
    if not text.strip():
        return {}
    data = json.loads(text)  # JSON with comments raises → caller reports "edit by hand"
    if not isinstance(data, dict):
        raise ValueError("top level is not an object")
    servers = data.get("mcpServers")
    if servers is not None and not isinstance(servers, dict):
        raise ValueError('"mcpServers" is not an object')
    return data


def json_add(path, name, command):
    data = load_json(path)
    servers = data.get("mcpServers") or {}
    servers[name] = {"command": command}
    data["mcpServers"] = servers
    backup(path)
    write_atomic(path, json.dumps(data, indent=2) + "\n")


def json_remove(path, name):
    if not os.path.exists(path):
        return
    data = load_json(path)
    if (data.get("mcpServers") or {}).pop(name, None) is not None:
        backup(path)
        write_atomic(path, json.dumps(data, indent=2) + "\n")


HEADER = re.compile(r"^\s*\[\[?\s*([^\]]+?)\s*\]\]?\s*(#.*)?$")


def table_key(header):
    """'mcp_servers."over-the-shoulder".env' → ['mcp_servers', 'over-the-shoulder', 'env'] (any quoting)."""
    parts, cur, quote = [], "", None
    for ch in header:
        if quote:
            if ch == quote:
                quote = None
            else:
                cur += ch
        elif ch in "\"'":
            quote = ch
        elif ch == ".":
            parts.append(cur.strip())
            cur = ""
        else:
            cur += ch
    parts.append(cur.strip())
    return parts


def strip_tables(text, name):
    """Drops [mcp_servers.<name>] and its sub-tables (any quoting), keeping every other line."""
    out, dropping = [], False
    for line in text.splitlines(keepends=True):
        m = HEADER.match(line)
        if m:
            key = table_key(m.group(1))
            dropping = len(key) >= 2 and key[0] == "mcp_servers" and key[1] == name
        if not dropping:
            out.append(line)
    return "".join(out)


def toml_add(path, name, command):
    text = open(path).read() if os.path.exists(path) else ""
    new = strip_tables(text, name).rstrip("\n")
    block = '[mcp_servers."%s"]\ncommand = %s\nstartup_timeout_sec = 30\n' % (name, json.dumps(command))
    new = (new + "\n\n" if new else "") + block
    if new != text:
        backup(path)
        write_atomic(path, new)


def toml_remove(path, name):
    if not os.path.exists(path):
        return
    text = open(path).read()
    new = strip_tables(text, name)
    if new != text:
        backup(path)
        write_atomic(path, re.sub(r"\n{3,}", "\n\n", new))


def main(argv):
    cmds = {"json-add": (json_add, 3), "json-remove": (json_remove, 2), "toml-add": (toml_add, 3), "toml-remove": (toml_remove, 2)}
    if len(argv) < 2 or argv[1] not in cmds or len(argv) - 2 != cmds[argv[1]][1]:
        print(__doc__, file=sys.stderr)
        return 64
    fn, _ = cmds[argv[1]]
    try:
        fn(*argv[2:])
    except (ValueError, json.JSONDecodeError, UnicodeDecodeError) as e:
        print("couldn't safely edit %s (%s); left it unchanged" % (argv[2], e), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
