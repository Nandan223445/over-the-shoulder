// The menu-bar app: starts the MCP server, shows status (green ready / blue guiding / red problem),
// End guide, Connect an agent, and permissions. Launch flags: --status, --request, --demo, --spike,
// --selftest-eyes (test helpers).
import AppKit
import ApplicationServices
import Core

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var server: MCPServer?
    let tools = Tools(demo: CommandLine.arguments.contains("--demo"))
    var connect: ConnectWindow?
    var token = ""
    var tokenReset = false

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let args = CommandLine.arguments
        var tokenResult: (token: String, reset: Bool)?
        if !args.contains("--status") {
            do { tokenResult = try TokenStore.standard.loadReportingReset() } catch { RunLog.event("token_failed", ["error": "\(error)"]) }
        }
        if let (t, reset) = tokenResult {
            token = t
            tokenReset = reset
            if reset { RunLog.event("token_reset", [:]) }
            let s = MCPServer(token: t, tools: tools, includeSpike: args.contains("--spike"), includeDemo: args.contains("--demo"))
            s.onStateChange = { [weak self] in self?.refresh(); self?.writeStatus() }
            tools.onChange = { [weak self] in self?.refresh() }
            server = s
            s.start()
            let c = ConnectWindow(port: s.port, token: { [weak self] in self?.token ?? "" })
            c.onRotate = { [weak self] in self?.rotateToken() }
            connect = c
        }
        refresh()
        writeStatus()
        if args.contains("--status") { exit(0) }
        if args.contains("--request") { request() }
        if args.contains("--connect") { showConnect() }
        if args.contains("--selftest-eyes") {
            let extra = args.firstIndex(of: "--private-extra").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            let canary = args.firstIndex(of: "--private-canary").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "PRIVATE CANARY"
            Task { @MainActor in
                let lines = await SelfTest.eyes(privateExtra: extra, privateCanary: canary)
                let url = RunLog.url.deletingLastPathComponent().appendingPathComponent("selftest.txt")
                try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                exit(0)
            }
        }
        // Permissions can be granted while we run; re-check now and then so the icon turns green.
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    // Machine-readable status for scripts (launched via `open`, stdout is lost).
    func statusLine() -> String {
        "screenRecording=\(CGPreflightScreenCaptureAccess()) accessibility=\(AXIsProcessTrusted()) token=\(!token.isEmpty || tokenOK()) "
            + "mcp=\(server?.state ?? "off") guide=\(tools.guide == nil ? "idle" : "active")"
    }

    func writeStatus() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OverTheShoulder")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (statusLine() + "\n").write(to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }

    enum Health { case ready, guiding, problem(String) }

    var health: Health {
        if server == nil, !CommandLine.arguments.contains("--status") { return .problem("Couldn't create the access token — see Open logs folder") }
        if let s = server, s.state != "listening", s.state != "starting" { return .problem("Port \(s.port) is busy — quit the other app using it") }
        if !CGPreflightScreenCaptureAccess() { return .problem("Needs Screen Recording permission") }
        if !AXIsProcessTrusted() { return .problem("Needs Accessibility permission") }
        if tools.guide != nil { return .guiding }
        return .ready
    }

    func refresh() {
        let (symbol, color, line): (String, NSColor, String)
        switch health {
        case .ready: (symbol, color, line) = ("◎", .systemGreen, "Ready — waiting for your AI")
        case .guiding: (symbol, color, line) = ("◉", .systemBlue, "Guiding: \(tools.guide?.goal.prefix(40) ?? "")  (seeing your screen)")
        case .problem(let why): (symbol, color, line) = ("◎", .systemRed, why)
        }
        item.button?.attributedTitle = NSAttributedString(string: symbol, attributes: [
            .foregroundColor: color, .font: NSFont.systemFont(ofSize: 15, weight: .bold)])
        item.button?.setAccessibilityLabel("over-the-shoulder: \(line)")

        let menu = NSMenu()
        func add(_ title: String, _ action: Selector?) {
            let m = NSMenuItem(title: title, action: action, keyEquivalent: "")
            if action != nil { m.target = self }
            menu.addItem(m)
        }
        add("over-the-shoulder \(OTS.version)", nil)
        add(line, nil)
        if tokenReset { add("Token was reset — copy the new setup line", #selector(showConnect)) }
        menu.addItem(.separator())
        if tools.guide != nil { add("End guide", #selector(endGuide)) }
        add("Connect an agent…", #selector(showConnect))
        if case .problem = health { add("Request permissions", #selector(request)) }
        add("Open logs folder", #selector(openLogs))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }

    @objc func endGuide() { tools.endGuide(message: "Guide ended") }

    @objc func showConnect() {
        tokenReset = false
        refresh()
        connect?.show()
    }

    @objc func openLogs() { NSWorkspace.shared.open(RunLog.url.deletingLastPathComponent()) }

    func rotateToken() {
        guard let t = try? TokenStore.standard.rotate() else { return }
        token = t
        server?.setToken(t)
        RunLog.event("token_rotated", [:])
    }

    @objc func request() {
        _ = CGRequestScreenCaptureAccess()
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        refresh()
        writeStatus()
    }

    // The token must load without a prompt after a rebuild (see TokenStore for why not Keychain).
    func tokenOK() -> Bool { TokenStore.standard.peek() != nil }  // read-only: a status check never rotates
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
