// What the "Connect an agent" window shows (S2, D6, EO2). Pure strings so CoreChecks can cover them.
import Foundation

public enum SetupLine {
    public static let serverName = "over-the-shoulder"

    /// The stdio bridge inside the app. Every agent can launch it; it opens the app if needed and
    /// reads the token itself, so this is the recommended setup everywhere.
    public static let bridgePath = "/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp"

    /// Claude Code (terminal or the Claude desktop app's Code tab).
    public static let claudeCodeStdio =
        "claude mcp remove \(serverName) -s user 2>/dev/null; claude mcp add -s user \(serverName) -- \"\(bridgePath)\""

    /// For JSON configs (Claude desktop app, Cursor) and TOML (Codex).
    public static var jsonEntry: String { "\"\(serverName)\": { \"command\": \"\(bridgePath)\" }" }
    public static var codexEntry: String { "[mcp_servers.\"\(serverName)\"]\ncommand = \"\(bridgePath)\"\nstartup_timeout_sec = 30" }

    /// Where the app keeps its token (0600), as the shell should spell it.
    public static let tokenPathForShell = "$HOME/Library/Application Support/OverTheShoulder/token"

    /// The HTTP alternative for agents that only take a URL. The token is read from its file when the
    /// line runs, so it never sits on the clipboard or in shell history.
    public static func claudeCode(port: Int) -> String {
        "claude mcp remove \(serverName) -s user 2>/dev/null; "
            + "claude mcp add --transport http -s user \(serverName) http://127.0.0.1:\(port)/mcp "
            + "--header \"Authorization: Bearer $(cat \"\(tokenPathForShell)\")\""
    }

    /// The Claude Code permission rule that lets every over-the-shoulder tool run without a prompt (D6).
    /// The user adds it themselves; the app never edits their settings.
    public static let allowRule = "mcp__\(serverName)"

    public static let allowHelp = """
        So Claude Code doesn't ask before every step, add "\(allowRule)" to "permissions" → "allow" \
        in ~/.claude/settings.json (or answer "Yes, don't ask again" the first time).
        """

    public static let reconnectHelp = """
        With the setup above your AI opens OverTheShoulder by itself. If it still says the tools are \
        missing: in Claude Code run /mcp and choose Reconnect; in the Claude desktop app, restart it.
        """
}
