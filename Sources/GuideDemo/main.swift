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
        status.frame = NSRect(x: 30, y: 80, width: 460, height: 40)
        status.font = .systemFont(ofSize: 24, weight: .semibold)
        v.addSubview(status)
        window.contentView = v
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func print() { status.stringValue = "Printing page \(Int.random(in: 1...999))" }
    @objc func cancel() { status.stringValue = "Cancelled \(Int.random(in: 1...999))" }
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
