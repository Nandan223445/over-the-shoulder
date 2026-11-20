# over-the-shoulder

When an AI (Claude, Claude Code, Cursor, Codex…) tells you to do something by hand — click *Open Anyway*, turn on a setting, start a Jam in Spotify — over-the-shoulder shows you on your real screen: a ghost cursor glides to the spot, the button is highlighted, a small card says what to do, and it notices when you've done it (or clicked the wrong thing, or got stuck) and tells your AI.

It runs entirely on your Mac. The only thing that leaves it is what your AI asks to see during a guide: a screenshot with private apps hidden and passwords blacked out, plus whether each step got done.

## Install (Mac, about 5 minutes)

Needs macOS 14.5 (Sonoma) or newer and an administrator account (it installs into Applications).

```bash
git clone <this repo's URL>
cd over-the-shoulder
./install.sh
```

The installer:
1. Installs Apple's free developer tools if they're missing (a window pops up — click **Install**, then run `./install.sh` again).
2. Builds the app and puts it in **Applications**. macOS asks for your login password to sign it — type it and click **Allow** (not *Always Allow*). It asks once per install or update; that keeps other programs from quietly signing themselves as OverTheShoulder.
3. Opens the app (◎ in the menu bar) and asks for two permissions. In **System Settings → Privacy & Security**, turn on **OverTheShoulder** under:
   - **Screen & System Audio Recording** — so it can see where you are
   - **Accessibility** — so it can find buttons and notice your clicks
4. Asks which of your AI apps to connect, and sets them up.

The menu-bar icon is **green** when ready, **blue** while guiding you, **red** if something needs fixing (click it to see what).

## Use it

In your AI app, just ask:

> use over-the-shoulder to guide me through starting a Jam on Spotify

Your AI plans the steps; over-the-shoulder shows each one (**Step 1**, **Step 2**, … then **All done**). On the card: **Done**, **I can't find it**, and under **⋯** **It's not there**, **Skip**, **End guide**. Press Esc in your AI or click **End guide** any time.

The first time, your AI asks permission to use the tools — choose **Allow always**.

## Connecting AI apps

`./install.sh` does this for you. To do it by hand — every AI app uses the same command:

```
/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp
```

| AI app | How |
|---|---|
| **Claude Code** (terminal, or the Code tab of the Claude desktop app) | `claude mcp add -s user over-the-shoulder -- "/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp"` |
| **Claude desktop app** (chat) | Add to `~/Library/Application Support/Claude/claude_desktop_config.json` under `"mcpServers"`: `"over-the-shoulder": { "command": "/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp" }`, then quit and reopen Claude |
| **Cursor** | Same entry in `~/.cursor/mcp.json` under `"mcpServers"` |
| **Codex** | In `~/.codex/config.toml`: `[mcp_servers."over-the-shoulder"]` `command = "/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp"` `startup_timeout_sec = 30` |
| **Anything else that speaks MCP** | Add a local (stdio) server with the command above. URL-only apps can use `http://127.0.0.1:47823/mcp` with the header `Authorization: Bearer <token>`; the token is in `~/Library/Application Support/OverTheShoulder/token` (see the app's **Connect an agent…** window). |

That command opens OverTheShoulder by itself if it isn't running, so you don't have to remember to start it.

**Not supported:** claude.ai in a web browser — a website can't reach apps on your Mac. Use the Claude desktop app instead.

## Privacy

- Your AI only sees your screen when it calls `look` during a guide, or with a "stuck/wrong" report. The menu-bar icon is blue whenever a guide can see your screen.
- Never captured, never read: over-the-shoulder's own windows; Messages, Mail, 1Password, Bitwarden, Passwords, Keychain Access; notification banners; browser tabs of webmail, password vaults, chat apps and banks (Gmail, Outlook, WhatsApp, PayPal…).
- Anything that looks like a password, API key or token is blacked out in screenshots and removed from text.
- The connection only listens on your own Mac (`127.0.0.1`) and needs a secret token stored in a file only you can read.
- Logs (`~/Library/Logs/OverTheShoulder/`) contain events and timings only — never screen text, tokens or what you typed.

## Troubleshooting

| Problem | Fix |
|---|---|
| Icon is red: "Needs Screen Recording / Accessibility" | Turn on OverTheShoulder in System Settings → Privacy & Security (see Install step 3). Quit and reopen the app if it stays red. |
| Your AI says the over-the-shoulder tools are missing | Claude Code: run `/mcp` → Reconnect. Claude desktop app / Cursor: restart it. Or run `./install.sh` again. |
| "Another connection started this guide" | An older AI session still owns a guide. Click **End guide** on the card or in the menu bar, or wait 2 minutes. |
| The pointer is in the wrong place | Ask your AI to call `look` and point using the screenshot. |
| Port busy | Another app is using port 47823. Quit it and reopen OverTheShoulder. |
| Updating | `git pull && ./install.sh` — your permissions are kept. Your AI apps reconnect by themselves. |
| "Swift 6 or newer is needed" | Update Apple's developer tools: System Settings → General → Software Update. |
| "Another program is using OverTheShoulder's port" | Something else is using port 47823. Quit it, then open OverTheShoulder. |

Logs: menu bar ◎ → **Open logs folder** (or, if you have Node installed, `node scripts/report.mjs` for a summary).

## Uninstall

```bash
./uninstall.sh
```

## For developers

Swift (SwiftPM, no Xcode needed). Tests: `swift run CoreChecks` (logic), `scripts/test-agent-config.sh` (settings-file edits), `scripts/e2e-transport.sh` and `scripts/e2e-bridge.sh` (with the app running), and `node scripts/e2e.mjs` (app started with `--demo`; moves your mouse). Design: `docs/designs/over-the-shoulder.md`; plan and review history: `docs/plans/v1-plan.md`.
