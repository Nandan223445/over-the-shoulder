// The eyes, part 3: watching during a step (EO7).
//   FrameWatcher — one SCStream at 4 fps and 1/4 scale on the front app's windows only (never ours or private ones);
//                  each frame becomes a 64×40 grid of cell averages; one cell moving enough is a "change".
//   ClickWatcher — a global left-mouse-up monitor (observation only; we never click for the user).
import AppKit
import Core
import CoreMedia
import ScreenCaptureKit

@MainActor
final class FrameWatcher: NSObject {
    private var stream: SCStream?
    private let output = FrameOutput()
    private(set) var lastChange = Date.distantPast
    private(set) var watchedPID: pid_t?
    private var starting = false
    private var generation = 0  // bumps on stop(): a start that finishes after a stop shuts itself down
    nonisolated static let streamQueue = DispatchQueue(label: "dev.overtheshoulder.frames", qos: .userInitiated)

    /// Watches only the windows of the app the user is in (EO7), so a spinner in another window
    /// never counts as progress. Private apps are not streamed at all.
    func watch(pid: pid_t?) async {
        guard pid != watchedPID, !starting, CGPreflightScreenCaptureAccess() else { return }
        starting = true
        defer { starting = false }
        let gen = generation
        if watchedPID != nil { lastChange = Date() }  // switching apps is itself progress
        output.reset()
        guard let pid else { watchedPID = nil; await stopStream(); return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard gen == generation else { return }
            guard let app = content.applications.first(where: { $0.processID == pid }),
                  !Privacy.isPrivate(NSRunningApplication(processIdentifier: pid)), app.processID != getpid() else {
                watchedPID = pid  // known and deliberately not streamed
                await stopStream()
                return
            }
            let win = content.windows.filter { $0.owningApplication?.processID == pid && $0.isOnScreen }
            let display = content.displays.first { d in win.contains { $0.frame.intersects(d.frame) } } ?? content.displays.first
            guard let display else { await stopStream(); return }
            let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
            if let s = stream {
                try await s.updateContentFilter(filter)
                watchedPID = pid
            } else {
                let cfg = SCStreamConfiguration()
                cfg.width = max(96, display.width / 4)
                cfg.height = max(60, display.height / 4)
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 4)
                cfg.queueDepth = 3
                cfg.showsCursor = false
                cfg.pixelFormat = kCVPixelFormatType_32BGRA
                output.onChange = { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        let now = Date()
                        if now.timeIntervalSince(self.lastChange) > 2 { RunLog.event("screen_change", [:]) }
                        self.lastChange = now
                    }
                }
                let s = SCStream(filter: filter, configuration: cfg, delegate: nil)
                try s.addStreamOutput(output, type: .screen, sampleHandlerQueue: FrameWatcher.streamQueue)
                try await s.startCapture()
                guard gen == generation else { try? await s.stopCapture(); return }  // stopped while starting
                stream = s
                watchedPID = pid
            }
        } catch {
            watchedPID = nil  // a later tick retries
            RunLog.event("watcher_failed", ["error": "\(error)"])
        }
    }

    func stop() {
        generation += 1
        watchedPID = nil
        output.reset()
        Task { await stopStream() }
    }

    private func stopStream() async {
        let s = stream
        stream = nil
        try? await s?.stopCapture()
    }
}

/// Runs on the eyes queue. Each frame becomes a grid of cell averages; if any cell moves by more than
/// the threshold, the screen changed. Per-cell (not whole-screen) so a one-line text change counts.
final class FrameOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    var onChange: (() -> Void)?
    private var previous: [UInt8]?
    static let threshold = 3   // 0–255 luma change in one cell (frames are raw, so a static screen diffs to 0)

    func reset() { FrameWatcher.streamQueue.async { self.previous = nil } }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let px = sb.imageBuffer, let sig = FrameOutput.signature(px) else { return }
        defer { previous = sig }
        guard let prev = previous else { return }
        if FrameOutput.changed(prev, sig) { onChange?() }
    }

    static func changed(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        for i in 0..<a.count where abs(Int(a[i]) - Int(b[i])) >= threshold { return true }
        return false
    }

    /// Mean luma of every pixel in each cell of a cols×rows grid (BGRA).
    static func signature(_ px: CVPixelBuffer, cols: Int = 64, rows: Int = 40) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(px, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(px) else { return nil }
        let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), stride = CVPixelBufferGetBytesPerRow(px)
        guard w >= cols, h >= rows else { return nil }
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sums = [Int](repeating: 0, count: cols * rows), counts = [Int](repeating: 0, count: cols * rows)
        for y in 0..<h {
            let r = y * rows / h
            let row = p + y * stride
            for x in 0..<w {
                let o = x * 4
                let cell = r * cols + x * cols / w
                sums[cell] += (Int(row[o]) * 29 + Int(row[o + 1]) * 150 + Int(row[o + 2]) * 77) >> 8
                counts[cell] += 1
            }
        }
        return zip(sums, counts).map { UInt8($0 / max($1, 1)) }
    }
}

@MainActor
final class ClickWatcher {
    private var monitor: Any?
    var onMouseUp: ((CGPoint) -> Void)?   // global top-left point
    private(set) var lastInput = Date.distantPast  // the user's last click or key press

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .keyUp]) { [weak self] e in
            let isClick = e.type == .leftMouseUp
            let p = Screens.toGlobal(NSEvent.mouseLocation)
            MainActor.assumeIsolated {
                self?.lastInput = Date()
                if isClick { self?.onMouseUp?(p) }
            }
        }
        if monitor == nil { RunLog.event("click_monitor_unavailable", [:]) }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }
}
