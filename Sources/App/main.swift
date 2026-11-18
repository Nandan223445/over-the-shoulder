// Spike 1: a signed menu-bar app that holds its own permissions (Screen Recording, Accessibility)
// and its token file, so we can check they survive a rebuild.
import AppKit
import ApplicationServices
import Core

final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "◎"
        refresh()
        writeStatus()
        if CommandLine.arguments.contains("--status") { exit(0) }
        if CommandLine.arguments.contains("--request") { request() }
    }

    func statusLine() -> String {
        "screenRecording=\(CGPreflightScreenCaptureAccess()) accessibility=\(AXIsProcessTrusted()) token=\(tokenOK())"
    }

    // Launched via `open`, stdout is lost; the status goes to a file the build scripts read.
    func writeStatus() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OverTheShoulder")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (statusLine() + "\n").write(to: dir.appendingPathComponent("status.txt"), atomically: true, encoding: .utf8)
    }

    func refresh() {
        let menu = NSMenu()
        menu.addItem(withTitle: "over-the-shoulder \(OTS.version)", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: statusLine(), action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Request permissions", action: #selector(request), keyEquivalent: "")
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for m in menu.items where m.action == #selector(request) { m.target = self }
        item.menu = menu
    }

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
let delegate = AppDelegate()
app.delegate = delegate
app.run()
