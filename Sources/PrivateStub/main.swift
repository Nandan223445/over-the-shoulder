// Test fixture (EO1): stands in for Messages/1Password. In --demo mode its bundle id is on the
// private list, so its window must never appear in a screenshot or text result.
import AppKit

final class Stub: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "PrivateStub"
        let phrase = CommandLine.arguments.dropFirst().first ?? "PRIVATE STUB"
        let l = NSTextField(labelWithString: phrase)
        l.font = .boldSystemFont(ofSize: 40)
        l.frame = NSRect(x: 20, y: 50, width: 480, height: 60)
        window.contentView?.addSubview(l)
        window.setFrameOrigin(NSPoint(x: 120, y: 120))
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let s = MainActor.assumeIsolated { Stub() }
app.delegate = s
app.run()
