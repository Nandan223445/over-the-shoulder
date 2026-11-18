// `--selftest-eyes [--private-extra <bundle id>]`: proves the capture filter works on this Mac.
//   1. Shows a canary window from this app; a capture that includes us must read it (control),
//      the real capture must not (self-exclusion).
//   2. With --private-extra, text in that app must be readable unfiltered and gone once the app
//      is treated as private (the same mechanism that hides Messages, Mail, 1Password...).
// Results go to ~/Library/Logs/OverTheShoulder/selftest.txt. Recognized text is never written,
// only whether the canaries were found.
import AppKit
import Core

@MainActor
enum SelfTest {
    static func eyes(privateExtra: String?, privateCanary: String) async -> [String] {
        var lines: [String] = []
        func line(_ s: String) { lines.append(s) }
        let cap = Capture()

        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main!
        let rect = NSRect(x: screen.frame.midX - 400, y: screen.frame.midY - 80, width: 800, height: 160)
        let w = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        w.level = .floating
        w.backgroundColor = .white
        let label = NSTextField(labelWithString: "OTS SELF CANARY QZX")
        label.font = .boldSystemFont(ofSize: 56)
        label.textColor = .black
        label.frame = NSRect(x: 20, y: 40, width: 760, height: 80)
        w.contentView?.addSubview(label)
        w.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 800_000_000)

        do {
            let t0 = Date()
            let control = try await cap.snapshot(excludeSelf: false)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let real = try await cap.snapshot()
            let saw = !TextMatch.find("SELF CANARY", in: control.texts).isEmpty
            let leaked = !TextMatch.find("SELF CANARY", in: real.texts).isEmpty
            line("self_control_found=\(saw)")
            line("self_excluded=\(!leaked)")
            line("snapshot_ms=\(ms) size=\(real.mapping.width)x\(real.mapping.height) jpeg_kb=\(real.jpeg.count / 1024) texts=\(real.texts.count)")
            if let jam = TextMatch.find("Start a Jam", in: real.texts).first {
                line("start_a_jam_box=\(Int(jam.rect.minX)),\(Int(jam.rect.minY)),\(Int(jam.rect.width))x\(Int(jam.rect.height)) conf=\(jam.confidence)")
            } else {
                line("start_a_jam_box=not_on_screen")
            }
        } catch {
            line("capture_error=\(error)")
        }
        w.close()

        if let extra = privateExtra {
            do {
                let before = try await cap.snapshot()
                PrivateApps.bundleIDs.insert(extra)
                let after = try await cap.snapshot()
                PrivateApps.bundleIDs.remove(extra)
                line("private_control_found=\(!TextMatch.find(privateCanary, in: before.texts).isEmpty)")
                line("private_hidden=\(TextMatch.find(privateCanary, in: after.texts).isEmpty) hidden_apps=\(after.hiddenApps)")
            } catch {
                line("private_error=\(error)")
            }
        }
        return lines
    }
}
