// "Connect an agent" (S2): the setup line (it reads the token from its 0600 file when run, so no secret is
// shown, copied or kept in shell history), the allow rule, reconnect help, and token rotation.
import AppKit
import Core

@MainActor
final class ConnectWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let port: Int
    private var token: () -> String
    var onRotate: (() -> Void)?
    private var notice = ""

    init(port: Int, token: @escaping () -> String) {
        self.port = port
        self.token = token
    }

    func show(notice: String = "") {
        self.notice = notice
        let w = window ?? makeWindow()
        window = w
        w.contentView = content()
        NSApp.activate(ignoringOtherApps: true)
        w.center()
        w.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 460), styleMask: [.titled, .closable],
                         backing: .buffered, defer: false)
        w.title = "Connect an agent"
        w.isReleasedWhenClosed = false
        w.delegate = self
        return w
    }

    private func text(_ s: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, mono: Bool = false,
                      color: NSColor = .labelColor) -> NSTextField {
        let f = NSTextField(wrappingLabelWithString: s)
        f.font = mono ? .monospacedSystemFont(ofSize: size - 1, weight: weight) : .systemFont(ofSize: size, weight: weight)
        f.textColor = color
        f.preferredMaxLayoutWidth = 510
        f.isSelectable = true
        return f
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }

    private func content() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 22, bottom: 18, right: 22)
        if !notice.isEmpty { stack.addArrangedSubview(text(notice, weight: .semibold, color: .systemOrange)) }
        stack.addArrangedSubview(text("Easiest: run ./install.sh from the download — it sets up every AI app you have.", weight: .semibold))
        stack.addArrangedSubview(text("Claude Code — run this once in Terminal:", weight: .semibold))
        stack.addArrangedSubview(text(SetupLine.claudeCodeStdio, mono: true, color: .secondaryLabelColor))
        stack.addArrangedSubview(text("Claude desktop app, Cursor, Codex or any other AI: add a local (stdio) tool with this command:", weight: .semibold))
        stack.addArrangedSubview(text(SetupLine.bridgePath, mono: true, color: .secondaryLabelColor))
        let row = NSStackView()
        row.orientation = .horizontal
        row.addArrangedSubview(button("Copy Claude Code line", #selector(copyLine)))
        row.addArrangedSubview(button("Copy command path", #selector(copyPath)))
        row.addArrangedSubview(button("Copy allow rule", #selector(copyRule)))
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(text(SetupLine.allowHelp, size: 12, color: .secondaryLabelColor))
        stack.addArrangedSubview(text(SetupLine.reconnectHelp, size: 12, color: .secondaryLabelColor))
        stack.addArrangedSubview(text("Only takes a URL? \(SetupLine.httpURL(port: port)) with the header Authorization: Bearer <token> (the token is in \(SetupLine.tokenPathForShell)).",
                                      size: 11, color: .tertiaryLabelColor))
        stack.addArrangedSubview(button("Change token…", #selector(rotate)))
        stack.frame = NSRect(x: 0, y: 0, width: 600, height: 460)
        return stack
    }

    @objc private func copyLine() {
        copy(SetupLine.claudeCodeStdio)
        RunLog.event("setup_line_copied", [:])
    }

    @objc private func copyRule() { copy(SetupLine.allowRule) }
    @objc private func copyPath() { copy(SetupLine.bridgePath) }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @objc private func rotate() {
        let a = NSAlert()
        a.messageText = "Change the token?"
        a.informativeText = "Connected agents stop working until you copy the new setup line and run it again."
        a.addButton(withTitle: "Change token")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        onRotate?()
        show(notice: "Token changed — copy the new setup line and run it in Terminal.")
    }
}
