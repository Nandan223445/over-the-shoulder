// Test fixture (EO1): a separate app with its own bundle id, so the e2e exercises the real paths:
// the global click monitor, the capture filter (only *our* app is excluded), and AX lookups.
import AppKit

final class Demo: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let status = NSTextField(labelWithString: "Waiting")

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 520, height: 260), styleMask: [.titled, .closable],
                          backing: .buffered, defer: false)
        window.title = "GuideDemo"
        let v = NSView(frame: window.contentRect(forFrameRect: window.frame))
        func button(_ title: String, x: CGFloat, _ action: Selector) {
            let b = NSButton(title: title, target: self, action: action)
            b.frame = NSRect(x: x, y: 150, width: 140, height: 32)
            b.bezelStyle = .rounded
            v.addSubview(b)
        }
        button("Print", x: 30, #selector(print))
        button("Open Anyway", x: 190, #selector(open))
        button("Cancel", x: 350, #selector(cancel))
        // A fake key-shaped string (random each launch): look() must black it out and redact it (T7).
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789")
        let key = "sk-demo-" + String((0..<28).map { _ in chars.randomElement()! })
        let keyFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OverTheShoulder/guidedemo-fake-key.txt")
        try? key.write(to: keyFile, atomically: true, encoding: .utf8)  // so the e2e knows what must not leak
        let fake = NSTextField(labelWithString: "API key: " + key)
        fake.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        fake.frame = NSRect(x: 30, y: 30, width: 470, height: 24)
        v.addSubview(fake)
        status.frame = NSRect(x: 30, y: 80, width: 460, height: 40)
        status.font = .systemFont(ofSize: 24, weight: .semibold)
        v.addSubview(status)
        window.contentView = v
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // Like real controls, each click visibly changes something (alternating, so repeats change too).
    var prints = 0
    @objc func print() {
        prints += 1
        status.stringValue = prints % 2 == 1 ? "Printing…" : "Printer offline — check the cable"
    }
    @objc func cancel() { status.stringValue = status.stringValue == "Cancelled" ? "Waiting" : "Cancelled" }
    @objc func open() {
        status.stringValue = "Opened it"
        window.title = "GuideDemo — opened"
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let d = MainActor.assumeIsolated { Demo() }
app.delegate = d
app.run()
