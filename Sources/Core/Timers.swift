// Session and step clocks as pure functions of time (EO11), so the order of expiries is testable.
//   step:    stall_s with no progress → stall; timeout_s since start → timeout (timeout wins a tie)
//   session: idle 120 s only while no step is active or pending;
//            a returned `pending` with no `wait` for 180 s → pending orphan;
//            a cancelled call starts a 10 s grace: a new call resumes, otherwise the step ends.
import Foundation

public enum SessionEnd: String, Sendable {
    case idle, pendingOrphan = "pending_orphan"
}

public struct SessionClock: Sendable {
    public static let idle: TimeInterval = 120
    public static let pendingGrace: TimeInterval = 180
    public static let cancelGrace: TimeInterval = 10

    public var lastActivity: Date
    public var stepActive = false
    public var pendingSince: Date?   // set when a call returns pending; cleared when wait attaches

    public init(now: Date) { lastActivity = now }

    public func expired(now: Date) -> SessionEnd? {
        if let p = pendingSince { return now.timeIntervalSince(p) > SessionClock.pendingGrace ? .pendingOrphan : nil }
        if stepActive { return nil }  // a step with an attached call never idles out
        return now.timeIntervalSince(lastActivity) > SessionClock.idle ? .idle : nil
    }
}

public struct StepClock: Sendable {
    public let started: Date
    public var lastProgress: Date
    public let stallS: Double
    public let timeoutS: Double
    public var stallFired = false

    public init(started: Date, stallS: Double, timeoutS: Double) {
        self.started = started
        self.lastProgress = started
        self.stallS = stallS
        self.timeoutS = timeoutS
    }

    /// Timeout is terminal; a stall fires once per quiet spell and is reported as `stuck(stalled)`.
    public func due(now: Date) -> StepEvent? {
        if now.timeIntervalSince(started) >= timeoutS { return .timeout }
        if !stallFired, now.timeIntervalSince(lastProgress) >= stallS { return .stall }
        return nil
    }

    public mutating func progress(now: Date) {
        lastProgress = now
        stallFired = false
    }
}
