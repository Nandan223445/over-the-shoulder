// Tool handlers. T2 implements the session tools; guide_step/wait arrive in T6, look in T3.
import AppKit
import Core
import Foundation

@MainActor
final class Tools {
    struct GuideSession {
        let id: String
        let goal: String
        let mcpSession: String
        let started: Date
    }

    private(set) var guide: GuideSession?
    private(set) var lastSnapshot: Snapshot?  // one per session (memory bound), stale after 30 s
    let capture = Capture()
    var onChange: (() -> Void)?

    func call(_ name: String, _ args: [String: Any], session: String, token: CallToken) async -> ([String: Any], Bool, Data?) {
        let t0 = Date()
        if name == "look" {
            let (payload, isError, jpeg) = await look()
            RunLog.event("tool_call", ["tool": name, "ms": Int(Date().timeIntervalSince(t0) * 1000), "error": isError])
            return (payload, isError, jpeg)
        }
        let (payload, isError) = await dispatch(name, args, session: session, token: token)
        RunLog.event("tool_call", ["tool": name, "ms": Int(Date().timeIntervalSince(t0) * 1000), "error": isError,
                                   "cancelled": token.cancelReason ?? ""])
        return (payload, isError, nil)
    }

    /// Screenshot (self and private apps hidden) + on-screen text + the front app's controls.
    func look() async -> ([String: Any], Bool, Data?) {
        guard guide != nil else { return (["error": "no_session", "detail": "call start_guide first"], true, nil) }
        let snap: Snapshot
        do {
            snap = try await capture.snapshot()
        } catch CaptureError.noPermission {
            return (["error": "no_screen_permission", "detail": "the user must allow Screen Recording for OverTheShoulder"], true, nil)
        } catch {
            return (["error": "capture_failed", "detail": "\(error)"], true, nil)
        }
        lastSnapshot = snap
        let front = NSWorkspace.shared.frontmostApplication
        var controls: [[String: Any]] = []
        if let front, AXIsProcessTrusted(), !PrivateApps.bundleIDs.contains(front.bundleIdentifier ?? "") {
            let pid = front.processIdentifier
            let items = await withCheckedContinuation { cont in TextFinder.queue.async { cont.resume(returning: AX.controls(pid: pid)) } }
            controls = items.compactMap { it in
                let r = snap.mapping.toImage(it.rect)
                guard r.maxX > 0, r.maxY > 0, r.minX < Double(snap.mapping.width), r.minY < Double(snap.mapping.height) else { return nil }
                return ["role": it.role, "label": it.label, "x": Int(r.minX), "y": Int(r.minY), "w": Int(r.width), "h": Int(r.height)]
            }
        }
        let payload: [String: Any] = [
            "snapshot_id": snap.id, "width": snap.mapping.width, "height": snap.mapping.height,
            "mapping": snap.mapping.json, "front_app": front?.localizedName ?? "",
            "texts": snap.texts.prefix(400).map(\.json), "controls": controls,
            "hidden_private_apps": snap.hiddenApps,
            "note": "Coordinates are pixels in this image. Use target.xy with this snapshot_id within 30 s.",
        ]
        return (payload, false, snap.jpeg)
    }

    private func dispatch(_ name: String, _ args: [String: Any], session: String, token: CallToken) async -> ([String: Any], Bool) {
        switch name {
        case "start_guide":
            guard let goal = (args["goal"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty else {
                return (["error": "invalid_args", "detail": "goal is required"], true)
            }
            if let g = guide {
                return (["error": "session_active", "session_id": g.id, "detail": "call end_guide first"], true)
            }
            let g = GuideSession(id: UUID().uuidString, goal: goal, mcpSession: session, started: Date())
            guide = g
            onChange?()
            return (["session_id": g.id], false)

        case "end_guide":
            guard let g = guide else { return (["status": "ended", "detail": "no session was open"], false) }
            guide = nil
            lastSnapshot = nil
            onChange?()
            return (["status": "ended", "session_id": g.id], false)

        case "guide_step", "wait":
            guard guide != nil else { return (["error": "no_session", "detail": "call start_guide first"], true) }
            return (["error": "not_implemented", "detail": "\(name) arrives in a later build step"], true)

        case "spike_block":
            let seconds = max(0, min((args["seconds"] as? NSNumber)?.doubleValue ?? 0, 3600))
            let start = Date()
            RunLog.event("spike_block_start", ["seconds": seconds])
            while Date().timeIntervalSince(start) < seconds, !token.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            let held = Date().timeIntervalSince(start)
            RunLog.event("spike_block_end", ["held_s": (held * 10).rounded() / 10, "cancelled": token.cancelReason ?? ""])
            return (["held_s": (held * 10).rounded() / 10], false)

        default:
            return (["error": "unknown_tool"], true)
        }
    }

    /// DELETE of the MCP session ends a guide it owns.
    func mcpSessionEnded(_ sid: String) {
        if guide?.mcpSession == sid {
            guide = nil
            lastSnapshot = nil
            onChange?()
        }
    }
}

/// Append-only JSON-lines log (T9 formalizes it). Never logs tokens or tool arguments.
enum RunLog {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/OverTheShoulder")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("run.jsonl")
    }()

    static func event(_ name: String, _ fields: [String: Any]) {
        var obj = fields
        obj["event"] = name
        obj["ts"] = ISO8601DateFormatter().string(from: Date())
        var line = MCPCore.encode(obj)
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
}
