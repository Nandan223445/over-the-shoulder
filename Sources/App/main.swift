// Spike 1: a signed menu-bar app that holds its own permissions (Screen Recording, Accessibility)
// and its token file, so we can check they survive a rebuild.
import AppKit
import ApplicationServices
import Core

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    var server: MCPServer?
    let tools = Tools(demo: CommandLine.arguments.contains("--demo"))

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "◎"
        if !CommandLine.arguments.contains("--status"), let token = try? TokenStore.standard.load() {
            let s = MCPServer(token: token, tools: tools, includeSpike: CommandLine.arguments.contains("--spike"),
                                includeDemo: CommandLine.arguments.contains("--demo"))
            s.onStateChange = { [weak self] in self?.refresh(); self?.writeStatus() }
            tools.onChange = { [weak self] in self?.refresh() }
            server = s
            s.start()
        }
        refresh()
        writeStatus()
        if CommandLine.arguments.contains("--status") { exit(0) }
        if CommandLine.arguments.contains("--request") { request() }
        if CommandLine.arguments.contains("--selftest-eyes") {
            let args = CommandLine.arguments
            let extra = args.firstIndex(of: "--private-extra").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
            let canary = args.firstIndex(of: "--private-canary").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "PRIVATE CANARY"
            Task { @MainActor in
                let lines = await SelfTest.eyes(privateExtra: extra, privateCanary: canary)
                let url = RunLog.url.deletingLastPathComponent().appendingPathComponent("selftest.txt")
                try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
                exit(0)
            }
        }
    }

    func statusLine() -> String {
        "screenRecording=\(CGPreflightScreenCaptureAccess()) accessibility=\(AXIsProcessTrusted()) token=\(tokenOK()) mcp=\(server?.state ?? "off") guide=\(tools.guide == nil ? "idle" : "active")"
    }

    // Launched via `open`, stdout is lost; the status goes to a file the build scripts read.
    func writeStatus() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OverTheShoulder")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (statusLine() + "\n").write(to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }

    func refresh() {
        item.button?.title = tools.guide == nil ? "◎" : "◉"  // filled while a guide session can see the screen
        let menu = NSMenu()
        menu.addItem(withTitle: "over-the-shoulder \(OTS.version)", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: statusLine(), action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        if tools.guide != nil {
            menu.addItem(withTitle: "End guide", action: #selector(endGuide), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Request permissions", action: #selector(request), keyEquivalent: "")
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for m in menu.items where m.action == #selector(request) || m.action == #selector(endGuide) { m.target = self }
        item.menu = menu
    }

    @objc func endGuide() { tools.endGuide(message: "Guide ended") }

    @objc func request() {
        _ = CGRequestScreenCaptureAccess()
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        refresh()
        writeStatus()
    }

    // The token must load without a prompt after a rebuild (see TokenStore for why not Keychain).
    func tokenOK() -> Bool { (try? TokenStore.standard.load()) != nil }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
