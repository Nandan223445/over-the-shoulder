// Runs guide steps (T6). All step state lives here, on the main actor, so transitions are serialized
// and the first terminal transition wins (one result per step).
//
//  guide_step ─► resolve target (AX → on-screen text → look() xy) ─► overlay + watchers ─► attach
//  attach: wait ≤25 s for a terminal result, else return `pending`; `wait(step_id)` re-attaches.
//  tick (4 Hz): session expiry, cancel grace, stall/timeout, then observe: postcondition + re-track.
//  click: outside the target, on another control, and the screen changes → wrong click (2 → wrong).
import AppKit
import Core

struct StepResult {
    var payload: [String: Any]
    var isError = false
    var jpeg: Data?
}

@MainActor
final class StepRunner {
    static let deadline: TimeInterval = 25
    static let resultTTL: TimeInterval = 60
    static let lostLimit: TimeInterval = 10
    static let wrongGrace: TimeInterval = 1.5
    static let ocrEvery: TimeInterval = 1.0

    final class Step {
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        let spec: StepSpec
        var machine = StepMachine()
        var clock: StepClock
        var target: Candidate?
        var lastSeen = Date()
        var wrongClicks = 0
        var attached = 0
        var cancelledAt: Date?
        var result: StepResult?
        var finishedAt: Date?
        var lastOCR = Date.distantPast
        var texts: [TextBox] = []
        var value: String?
        var alreadyDone = false
        var passedAtFirstCheck: Bool?      // the done_when result on the step's first check
        var candidates: [Candidate] = []
        var isPrivate = false              // the user is in a private app/site: check, never return labels or values
        let generation: Int

        init(_ spec: StepSpec, now: Date, generation: Int) {
            self.spec = spec
            self.generation = generation
            clock = StepClock(started: now, stallS: spec.stallS, timeoutS: spec.timeoutS)
        }
    }

    enum Resolution {
        case found(Candidate), none([Candidate]), tie([Candidate]), stale, noTarget
    }

    let overlay: OverlayController
    let capture: Capture
    let frames = FrameWatcher()
    let clicks = ClickWatcher()
    var snapshot: () -> Snapshot? = { nil }
    var storeSnapshot: (Snapshot) -> Void = { _ in }
    var onSessionExpired: ((SessionEnd) -> Void)?
    var onUserEndedGuide: (() -> Void)?
    var sessionClock: SessionClock?

    private(set) var current: Step?
    private var finished: [String: Step] = [:]
    private var generation = 0            // bumps when a session ends; stale async work checks it
    private var timer: Timer?
    private var observing = false
    private var lastOtherFront: NSRunningApplication?

    init(overlay: OverlayController, capture: Capture) {
        self.overlay = overlay
        self.capture = capture
        overlay.onAction = { [weak self] a in self?.userAction(a) }
        clicks.onMouseUp = { [weak self] p in self?.mouseUp(p) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: tool entry points

    func begin(_ spec: StepSpec, token: CallToken) async -> StepResult {
        if let c = current, !c.machine.state.isTerminal {
            return StepResult(payload: ["error": "step_active", "step_id": c.id, "detail": "call wait(step_id) for the active step"], isError: true)
        }
        let step = Step(spec, now: Date(), generation: generation)
        current = step
        sessionClock?.stepActive = true
        let front = frontApp()
        step.isPrivate = Privacy.isPrivate(front)
        let resolution = await resolve(spec.target, front: front, step: step)
        // The session may have ended while we were looking (end_guide, DELETE, idle): never show a card then.
        guard current === step, step.machine.state == .resolving, step.generation == generation, sessionClock != nil else {
            return StepResult(payload: ["status": "ended", "user_reason": "session_ended", "step_id": step.id])
        }
        switch resolution {
        case .stale:
            current = nil
            sessionClock?.stepActive = false
            return StepResult(payload: ["error": "stale_snapshot", "detail": "target.xy needs the snapshot_id from a look() in the last 30 s; call look() again"], isError: true)
        case .noTarget:
            step.machine.apply(.found)
            overlay.showStep(id: step.id, say: spec.say, why: spec.why, target: nil, label: nil)
        case .found(let c):
            step.target = c
            step.machine.apply(.found)
            overlay.showStep(id: step.id, say: spec.say, why: spec.why, target: c.rect, label: c.label.isEmpty ? nil : c.label)
        case .none(let cands):
            step.candidates = cands
            fire(step, .none)
        case .tie(let cands):
            step.candidates = cands
            fire(step, .tie)
        }
        RunLog.event("step_start", ["step": step.id, "state": step.machine.state.rawValue, "source": step.target?.source ?? "none",
                                    "done_when": "\(spec.doneWhen)".prefix(40).description])
        if step.machine.state == .showing {
            clicks.start()
            await frames.watch(pid: front?.processIdentifier)
        }
        return await attach(step, token: token)
    }

    func wait(_ stepID: String, token: CallToken) async -> StepResult {
        if let c = current, c.id == stepID { return await attach(c, token: token) }
        if let f = finished[stepID], let r = f.result { return r }
        return StepResult(payload: ["error": "unknown_step", "detail": "no active or recent step with that id"], isError: true)
    }

    /// Blocks until the step ends or the deadline, whichever is first.
    private func attach(_ step: Step, token: CallToken) async -> StepResult {
        step.attached += 1
        step.cancelledAt = nil
        sessionClock?.pendingSince = nil
        defer { step.attached -= 1 }
        let start = Date()
        while true {
            if let r = step.result { return r }
            if token.isCancelled {
                if step.attached == 1 { step.cancelledAt = Date() }  // 10 s grace, then the step ends (EO4)
                return StepResult(payload: ["status": "cancelled"])
            }
            if Date().timeIntervalSince(start) >= StepRunner.deadline {
                if step.attached == 1 { sessionClock?.pendingSince = Date() }
                return StepResult(payload: ["status": "pending", "step_id": step.id,
                                            "hint": "The user is still working on this step. Call wait with this step_id now."])
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    // MARK: ending

    func userAction(_ a: UserAction) {
        if a == .endGuide {
            if let c = current { fire(c, .userEnd) }
            onUserEndedGuide?()
            return
        }
        guard let c = current, c.machine.state == .showing else { return }
        fire(c, a.event)
    }

    /// The guide session is over (end_guide, End guide, DELETE, idle or pending orphan).
    func endSession(message: String?, completed: Bool = false) {
        if let c = current { fire(c, .sessionEnd) }
        current = nil
        finished.removeAll()
        generation += 1
        sessionClock = nil
        stopWatching()
        overlay.ended(message, finished: completed)
    }

    private func stopWatching() {
        clicks.stop()
        frames.stop()
    }

    private func fire(_ step: Step, _ e: StepEvent) {
        guard step.machine.apply(e), step.machine.state.isTerminal, step.finishedAt == nil else { return }
        step.finishedAt = Date()
        sessionClock?.stepActive = false
        stopWatching()
        RunLog.event("step_end", ["step": step.id, "status": step.machine.outcome?.status ?? "", "reason": step.machine.outcome?.userReason ?? "",
                                  "wrong_clicks": step.wrongClicks, "s": Int(Date().timeIntervalSince(step.clock.started))])
        switch step.machine.state {
        case .done: overlay.stepComplete()
        case .ended:
            if e == .clientCancel { overlay.ended("Your AI stopped listening — guide paused") }
        case .skipped: overlay.waitingForAgent("Skipped. Your AI is picking the next step.")
        default: overlay.waitingForAgent("Checking with your AI…")
        }
        Task { @MainActor in
            step.result = await self.buildResult(step)
            if step.generation == self.generation { self.finished[step.id] = step }
        }
    }

    private func buildResult(_ step: Step) async -> StepResult {
        guard let o = step.machine.outcome else { return StepResult(payload: ["status": "ended"]) }
        var p: [String: Any] = ["status": o.status, "step_id": step.id]
        if let v = o.verified { p["verified"] = v }
        if let r = o.userReason { p["user_reason"] = r }
        // Labels and values come from other apps: redact key-shaped text, and return none at all when
        // the user is in a private app or site (the check still ran; only its words stay on the Mac).
        if step.alreadyDone { p["already_done"] = true }
        if let v = step.value, !step.isPrivate { p["value"] = Redactor.redact(v) }
        if !step.candidates.isEmpty, !step.isPrivate {
            p["candidates"] = step.candidates.prefix(12).map { c in
                var j = c.json
                j["label"] = Redactor.redact(c.label)
                return j
            }
        }
        var obs: [String: Any] = ["front_app": frontApp()?.localizedName ?? "", "wrong_clicks": step.wrongClicks,
                                  "elapsed_s": Int(Date().timeIntervalSince(step.clock.started))]
        if step.isPrivate { obs["private_app"] = true }
        if let t = step.target { obs["target"] = ["label": step.isPrivate ? "" : Redactor.redact(t.label), "source": t.source] }
        p["observation"] = obs
        p["hint"] = StepRunner.hints[o.status] ?? ""
        var jpeg: Data?
        if o.status == "stuck" || o.status == "wrong", let snap = try? await capture.snapshot() {
            storeSnapshot(snap)
            jpeg = snap.jpeg
            p["snapshot_id"] = snap.id
            p["mapping"] = snap.mapping.json
        }
        return StepResult(payload: p, jpeg: jpeg)
    }

    static let hints: [String: String] = [
        "done": "Send the next step, or end_guide if finished.",
        "stuck": "Look at the attached screenshot (or call look), then send a clearer or corrected step.",
        "wrong": "The user clicked the wrong thing twice. Check the screenshot and re-send the step, maybe with xy.",
        "target_not_found": "Nothing matched. Check candidates or call look() and use target.xy.",
        "ambiguous": "Several matches. Add target.near, or use target.xy from look().",
        "skipped": "The user skipped this step. Continue or ask why.",
        "ended": "The guide or this step was ended. Do not send more steps unless the user asks.",
    ]

    // MARK: resolving

    private func resolve(_ t: TargetSpec?, front: NSRunningApplication?, step: Step) async -> Resolution {
        guard let t else { return .noTarget }
        if let xy = t.xy {
            guard let snap = snapshot(), snap.id == xy.snapshotID, !Staleness.isStale(created: snap.created),
                  let pt = snap.mapping.toScreen(x: xy.x, y: xy.y) else { return .stale }
            return .found(Candidate(role: "xy", label: t.label ?? "", rect: CGRect(x: pt.x - 18, y: pt.y - 18, width: 36, height: 36), source: "xy"))
        }
        var axTie: [Candidate] = []
        var axCands: [Candidate] = []
        if let want = t.axLabel ?? t.text, let front, AXIsProcessTrusted() {
            let pid = front.processIdentifier
            axCands = await eyes { AX.candidates(pid: pid) }.map {
                Candidate(role: $0.role, label: $0.label, rect: $0.rect, onScreen: Screens.isOnScreen($0.rect), source: "ax")
            }
            switch Matcher.decide(axCands, want: want) {
            case .found(let c): return .found(c)
            case .ambiguous(let cs): if let c = nearest(cs, near: t.near, step: step) { return .found(c) }; axTie = cs
            case .missing: break
            }
        }
        if let want = t.text ?? t.axLabel {
            step.texts = (try? await capture.readScreen()) ?? []
            step.lastOCR = Date()
            let textCands = step.texts.map { Candidate(role: "text", label: $0.text, rect: $0.rect, source: "text") }
            switch Matcher.decide(textCands, want: want) {
            case .found(let c): return .found(c)
            case .ambiguous(let cs): if let c = nearest(cs, near: t.near, step: step) { return .found(c) }; return .tie(cs)
            case .missing: break
            }
        }
        if !axTie.isEmpty {
            if t.near != nil, step.texts.isEmpty { step.texts = (try? await capture.readScreen()) ?? [] }
            if let c = nearest(axTie, near: t.near, step: step) { return .found(c) }
            return .tie(axTie)
        }
        if step.isPrivate { return .none([]) }
        let suggestions = axCands.filter { AX.interactive.contains($0.role) }.prefix(8)
            + step.texts.prefix(8).map { Candidate(role: "text", label: Redactor.redact($0.text), rect: $0.rect, source: "text") }
        return .none(Array(suggestions))
    }

    /// With target.near, an ambiguous match picks the candidate closest to that text.
    private func nearest(_ cs: [Candidate], near: String?, step: Step) -> Candidate? {
        guard let near, !cs.isEmpty else { return nil }
        let anchors = step.texts.filter { Matcher.norm($0.text).contains(Matcher.norm(near)) }.map(\.rect)
        guard let a = anchors.first else { return nil }
        func d(_ r: CGRect) -> Double { hypot(r.midX - a.midX, r.midY - a.midY) }
        return cs.min { d($0.rect) < d($1.rect) }
    }

    // MARK: watching

    private func tick() {
        let now = Date()
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != getpid() { lastOtherFront = f }
        if let sc = sessionClock, let e = sc.expired(now: now) {
            onSessionExpired?(e)
            return
        }
        finished = finished.filter { now.timeIntervalSince($0.value.finishedAt ?? now) < StepRunner.resultTTL }
        guard let step = current, step.machine.state == .showing else { return }
        if let c = step.cancelledAt, step.attached == 0, now.timeIntervalSince(c) > SessionClock.cancelGrace {
            fire(step, .clientCancel)
            return
        }
        if frames.lastChange > step.clock.lastProgress { step.clock.progress(now: frames.lastChange) }
        if let e = step.clock.due(now: now) {
            fire(step, e)
            return
        }
        guard !observing else { return }
        observing = true
        Task { @MainActor in
            await self.observe(step)
            self.observing = false
        }
    }

    private func observe(_ step: Step) async {
        let now = Date()
        let front = frontApp()
        await frames.watch(pid: front?.processIdentifier)  // follows the user into another app
        guard step.machine.state == .showing else { return }
        let p = step.spec.doneWhen
        var needText = false
        if case .textVisible = p { needText = true }
        if step.target?.source == "text" { needText = true }
        if needText, now.timeIntervalSince(step.lastOCR) >= StepRunner.ocrEvery {
            step.texts = (try? await capture.readScreen()) ?? step.texts
            step.lastOCR = Date()
        }
        var f = Facts()
        f.texts = step.texts.map(\.text)
        if let front { f.frontmost = (front.localizedName ?? "", front.bundleIdentifier ?? "") }
        f.running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .map { ($0.localizedName ?? "", $0.bundleIdentifier ?? "") }
        // Only a change that follows the user's own click or key press counts: apps animate on their
        // own (Spotify's lyrics preview), and a guide must never say "done" before the user acted.
        let input = clicks.lastInput
        f.screenChanged = input > step.clock.started && frames.lastChange > input
        step.isPrivate = Privacy.isPrivate(front)
        f.since = step.clock.started
        if let pid = front?.processIdentifier, AXIsProcessTrusted() {
            if case .axValue = p { f.axValues = await eyes { AX.values(pid: pid) } }
            if case .windowTitle = p { f.windowTitle = await eyes { AX.windowTitle(pid: pid) } }
        }
        guard step.machine.state == .showing else { return }
        let r = Checks.evaluate(p, f)
        let first = step.passedAtFirstCheck ?? r.pass
        step.passedAtFirstCheck = first
        let acted = input > step.clock.started && frames.lastChange > input
        let d = Completion.decide(p, passNow: r.pass, passedAtFirstCheck: first, userActed: acted)
        if d.finish {
            step.value = r.value
            step.alreadyDone = d.alreadyDone
            fire(step, .postcondition)
            return
        }
        await retrack(step, front: front)
    }

    /// Follow a moving target; gone for 10 s → stuck(target_lost).
    private func retrack(_ step: Step, front: NSRunningApplication?) async {
        guard let t = step.target, t.source != "xy" else { return }
        var found: Candidate?
        if t.source == "ax", let pid = front?.processIdentifier {
            let cands = await eyes { AX.candidates(pid: pid, budget: 0.3) }.map {
                Candidate(role: $0.role, label: $0.label, rect: $0.rect, onScreen: Screens.isOnScreen($0.rect), source: "ax")
            }
            if case .found(let c) = Matcher.decide(cands, want: t.label) { found = c }
        } else if t.source == "text" {
            let cands = step.texts.map { Candidate(role: "text", label: $0.text, rect: $0.rect, source: "text") }
            if case .found(let c) = Matcher.decide(cands, want: t.label) { found = c }
        }
        guard step.machine.state == .showing else { return }
        if let c = found {
            step.lastSeen = Date()
            if abs(c.rect.minX - t.rect.minX) > 2 || abs(c.rect.minY - t.rect.minY) > 2 || abs(c.rect.width - t.rect.width) > 2 {
                step.target = c
                overlay.follow(c.rect, label: c.label)
            }
        } else if Date().timeIntervalSince(step.lastSeen) > StepRunner.lostLimit {
            fire(step, .targetLost)
        }
    }

    private func mouseUp(_ p: CGPoint) {
        guard let step = current, step.machine.state == .showing else { return }
        let now = Date()
        step.clock.progress(now: now)
        func skip(_ why: String) { RunLog.event("click_ignored", ["step": step.id, "why": why]) }
        guard now.timeIntervalSince(step.clock.started) > StepRunner.wrongGrace else { return skip("grace") }
        if let t = step.target, t.rect.insetBy(dx: -8, dy: -8).contains(p) { return skip("on_target") }
        let want = step.target.map { Matcher.norm($0.label) }
        let allow = Set(step.spec.allow.map(Matcher.norm))
        let pid = frontApp()?.processIdentifier
        Task { @MainActor in
            let hit = await self.eyes { AX.element(at: p) }
            var name: String?? = nil  // .some(nil) = count it, unnamed
            if let h = hit, AX.interactive.contains(h.role) || h.role == "dockitem" {
                // The name only appears on the user's own card ("That was Print"); it never reaches the agent.
                let l = Matcher.norm(h.label)
                if l == want || allow.contains(l) || (step.target.map { $0.rect.intersects(h.rect) } ?? false) { return skip("target_or_allowed") }
                name = .some(h.label.isEmpty ? nil : h.label)
            } else if let pid {
                // Apps that hide their controls from accessibility (Spotify): count only on a screen change.
                // Menu bars always have items, so only controls inside the app's windows count here.
                let n = await self.eyes { AX.controls(pid: pid, limit: 5, budget: 0.2, menuBar: false).count }
                if n < 3 { name = .some(nil) }
            }
            guard let label = name else { return skip("not_a_control:\(hit?.role ?? "none")") }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard step.machine.state == .showing else { return }
            guard self.frames.lastChange > now else { return skip("no_screen_change") }
            step.wrongClicks += 1
            RunLog.event("wrong_click", ["step": step.id, "n": step.wrongClicks, "named": label != nil])
            if step.wrongClicks >= 2 {
                self.fire(step, .wrongLimit)
            } else {
                self.overlay.wrongClick(label, id: step.id, say: step.spec.say)
            }
        }
    }

    // MARK: helpers

    /// The app the user is in (our own card never counts).
    func frontApp() -> NSRunningApplication? {
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != getpid() { return f }
        return lastOtherFront
    }

    /// Runs blocking AX work on the eyes queue.
    private func eyes<T>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { cont in AX.queue.async { cont.resume(returning: work()) } }
    }
}
