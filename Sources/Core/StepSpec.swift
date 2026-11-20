// guide_step arguments, validated into a domain struct (JSON stops at the MCP layer).
import Foundation

public struct TargetSpec: Sendable, Equatable {
    public var axLabel: String?
    public var text: String?
    public var near: String?
    public var xy: XY?

    public struct XY: Sendable, Equatable {
        public let snapshotID: String
        public let x: Double
        public let y: Double
    }

    public var isEmpty: Bool { axLabel == nil && text == nil && xy == nil }
    /// The label used for AX and OCR lookups, in that order.
    public var label: String? { axLabel ?? text }
}

public struct StepSpec: Sendable, Equatable {
    public var say: String
    public var why: String?
    public var target: TargetSpec?
    public var doneWhen: Postcondition
    public var allow: [String]
    public var stallS: Double
    public var timeoutS: Double

    /// A blocking guide_step/wait returns `pending` after this many seconds (Claude Code drops calls at 60 s; T2).
    public static let callDeadline: Double = 25
    public static let defaultStall: Double = 20
    public static let defaultTimeout: Double = 600

    static let known: Set<String> = ["say", "why", "target", "done_when", "allow", "stall_s", "timeout_s", "capture"]

    public static func parse(_ a: [String: Any]) -> Result<StepSpec, ArgError> {
        if let extra = a.keys.sorted().first(where: { !known.contains($0) }) {
            let hint = ["instruction": "say", "text": "say", "message": "say", "check": "done_when", "postcondition": "done_when",
                        "done": "done_when", "timeout": "timeout_s", "stall": "stall_s"][extra].map { " — did you mean \"\($0)\"?" } ?? ""
            return .failure(ArgError(extra, "unknown field\(hint) Fields: say, why, target, done_when, allow, stall_s, timeout_s"))
        }
        guard let say = (a["say"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !say.isEmpty else {
            return .failure(ArgError("say", "required: one short instruction for the user"))
        }
        guard say.count <= 300 else { return .failure(ArgError("say", "keep it under 300 characters")) }
        if a["capture"] != nil { return .failure(ArgError("capture", "not_in_v1: value capture arrives in round 2")) }

        var target: TargetSpec?
        if let t = a["target"] {
            guard let td = t as? [String: Any] else { return .failure(ArgError("target", "must be an object")) }
            var spec = TargetSpec()
            for (key, path) in [("ax_label", \TargetSpec.axLabel), ("text", \TargetSpec.text), ("near", \TargetSpec.near)] {
                if let v = td[key] {
                    guard let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
                        return .failure(ArgError("target.\(key)", "must be a non-empty string"))
                    }
                    spec[keyPath: path] = s
                }
            }
            if let xy = td["xy"] {
                guard let d = xy as? [String: Any], let sid = d["snapshot_id"] as? String,
                      let x = (d["x"] as? NSNumber)?.doubleValue, let y = (d["y"] as? NSNumber)?.doubleValue else {
                    return .failure(ArgError("target.xy", "needs snapshot_id (from look) and numeric x, y"))
                }
                spec.xy = .init(snapshotID: sid, x: x, y: y)
            }
            if spec.isEmpty { return .failure(ArgError("target", "give ax_label, text, or xy from a look() snapshot")) }
            target = spec
        }

        let done: Postcondition
        switch Postcondition.parse(a["done_when"]) {
        case .success(let p): done = p
        case .failure(let e): return .failure(e)
        }

        var allow: [String] = []
        if let al = a["allow"] {
            guard let arr = al as? [String] else { return .failure(ArgError("allow", "must be a list of labels")) }
            allow = arr
        }
        func seconds(_ key: String, _ def: Double, _ range: ClosedRange<Double>) -> Result<Double, ArgError> {
            guard let v = a[key] else { return .success(def) }
            guard let n = (v as? NSNumber)?.doubleValue, range.contains(n) else {
                return .failure(ArgError(key, "must be a number between \(Int(range.lowerBound)) and \(Int(range.upperBound))"))
            }
            return .success(n)
        }
        let stall: Double, timeout: Double
        switch seconds("stall_s", defaultStall, 2...600) { case .success(let v): stall = v; case .failure(let e): return .failure(e) }
        switch seconds("timeout_s", defaultTimeout, 5...3600) { case .success(let v): timeout = v; case .failure(let e): return .failure(e) }

        return .success(StepSpec(say: say, why: (a["why"] as? String).flatMap { $0.isEmpty ? nil : $0 }, target: target,
                                 doneWhen: done, allow: allow, stallS: stall, timeoutS: timeout))
    }
}
