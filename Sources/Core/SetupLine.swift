// What the "Connect an agent" window shows (S2, D6, EO2). Pure strings so CoreChecks can cover them.
import Foundation

public enum SetupLine {
    public static let serverName = "over-the-shoulder"

    /// Where the app keeps its token (0600), as the shell should spell it.
    public static let tokenPathForShell = "$HOME/Library/Application Support/OverTheShoulder/token"

    /// One idempotent line for Terminal: removes any old entry (e.g. after a token change), then adds.
    /// The token is read from its file when the line runs, so it never sits on the clipboard or in
    /// shell history (Claude Code still stores it in ~/.claude.json, as before).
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
        If your AI says the over-the-shoulder tools are missing: open OverTheShoulder first, \
        then in Claude Code run /mcp and choose Reconnect.
        """
}
