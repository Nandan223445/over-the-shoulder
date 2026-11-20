// T4: tables for the matcher, step machine, postconditions, args, redaction and timers.
import CoreGraphics
import Core
import Foundation

@MainActor func logicChecks() {
    matcherChecks()
    machineChecks()
    postconditionChecks()
    specChecks()
    privacyChecks()
    timerChecks()
    setupChecks()
    reviewFixChecks()
}

@MainActor func setupChecks() {
    let line = SetupLine.claudeCode(port: 47823)
    check(line.contains("http://127.0.0.1:47823/mcp"), "setup line has the URL")
    check(line.contains("Bearer $(cat \"$HOME/Library/Application Support/OverTheShoulder/token\")"),
          "setup line reads the token from its file (never on the clipboard or in history)")
    check(line.hasPrefix("claude mcp remove over-the-shoulder -s user"), "setup line replaces an old entry")
    check(SetupLine.allowRule == "mcp__over-the-shoulder", "allow rule names the server")
    check(SetupLine.claudeCodeStdio.hasSuffix("-- \"/Applications/OverTheShoulder.app/Contents/Helpers/ots-mcp\""), "Claude Code line launches the bridge")
    check(SetupLine.codexEntry.contains("[mcp_servers.\"over-the-shoulder\"]"), "Codex entry is a TOML table")
}

@MainActor func reviewFixChecks() {
    // Early "done" (review decision): screen-state checks must become true during the step.
    let text = Postcondition.textVisible("Opened it"), app = Postcondition.appInstalled("Rectangle")
    check(Completion.decide(text, passNow: true, passedAtFirstCheck: false, userActed: false) == (true, false), "text appears during the step → done")
    check(Completion.decide(text, passNow: true, passedAtFirstCheck: true, userActed: false) == (false, false), "text already on screen → not done until the user acts")
    check(Completion.decide(text, passNow: true, passedAtFirstCheck: true, userActed: true) == (true, false), "already-true text + user action → done")
    check(Completion.decide(app, passNow: true, passedAtFirstCheck: true, userActed: false) == (true, true), "already installed → done, flagged already_done")
    check(Completion.decide(app, passNow: false, passedAtFirstCheck: true, userActed: true) == (false, false), "not passing → never done")

    // Redaction beyond single lines.
    func box(_ t: String, _ x: Double, _ y: Double, _ w: Double = 200) -> TextBox { TextBox(text: t, rect: CGRect(x: x, y: y, width: w, height: 14), confidence: 1) }
    check(Redactor.isSecretLike("sk–ant–api03-AbCdEfGhIjKlMnOpQrStUv"), "OCR en-dash variant of a key is redacted")
    let wrapped = Redactor.secretBoxes([box("token sk-ant-api03-AbCd", 10, 10), box("EfGhIjKlMnOpQrStUvWx and more", 10, 26)])
    check(wrapped == [true, true], "a key wrapped onto the next line is blacked out on both lines (got \(wrapped))")
    let labelled = Redactor.secretBoxes([box("Password", 10, 10, 70), box("hunter2hunter", 90, 10, 100), box("Sign in", 10, 60, 60)])
    check(labelled == [false, true, false], "the value beside a Password label is blacked out (got \(labelled))")
    check(Redactor.secretBoxes([box("Open Anyway", 10, 10), box("Cancel", 10, 26)]) == [false, false], "ordinary UI text is kept")

    // Private websites in browsers.
    check(PrivateSites.isPrivate(bundleID: "com.google.Chrome", windowTitle: "Inbox (3) - me@example.com - Gmail"), "Gmail tab is private")
    check(PrivateSites.isPrivate(bundleID: "com.apple.Safari", windowTitle: "Bitwarden Web vault"), "password vault tab is private")
    check(!PrivateSites.isPrivate(bundleID: "com.apple.Safari", windowTitle: "Download Rectangle"), "ordinary tab is not private")
    check(!PrivateSites.isPrivate(bundleID: "com.apple.TextEdit", windowTitle: "Gmail notes"), "non-browsers are judged by bundle id only")
    check(!PrivateSites.isPrivate(bundleID: "com.apple.Safari", windowTitle: "Banking app tutorial"), "word match is whole-word (banking ≠ bank)")

    // Tool text tracks the real defaults.
    let gs = ToolCatalog.definitions().first { $0["name"] as? String == "guide_step" }!
    let props = (gs["inputSchema"] as! [String: Any])["properties"] as! [String: Any]
    check(((props["stall_s"] as! [String: Any])["description"] as! String).contains("default \(Int(StepSpec.defaultStall))"), "stall_s doc matches the default")
}

@MainActor func matcherChecks() {
    func c(_ label: String, _ role: String = "button", x: Double = 0, y: Double = 0, on: Bool = true) -> Candidate {
        Candidate(role: role, label: label, rect: CGRect(x: x, y: y, width: 80, height: 20), onScreen: on)
    }
    func label(_ r: MatchResult) -> String? { if case .found(let x) = r { return x.label }; return nil }

    check(label(Matcher.decide([c("Open Anyway"), c("Open")], want: "Open")) == "Open", "exact beats contains")
    check(label(Matcher.decide([c("Open Anyway", x: 0), c("Cancel", x: 300)], want: "open anyway")) == "Open Anyway", "case-insensitive")
    check(Matcher.decide([c("Save", x: 0), c("Save", x: 900)], want: "Save") == .ambiguous([c("Save", x: 0), c("Save", x: 900)]),
          "two far-apart equal matches → ambiguous")
    check(label(Matcher.decide([c("Save", x: 0, on: false), c("Save", x: 900)], want: "Save")) == "Save", "on-screen beats off-screen")
    if case .found(let m) = Matcher.decide([c("Jam", "image", x: 0), c("Jam", "statictext", x: 85)], want: "Jam") {
        check(m.rect.width == 165, "touching icon + caption merge into one target")
    } else { check(false, "touching matches are one target") }
    check(label(Matcher.decide([c("Save", "group", x: 0), c("Save", "button", x: 900)], want: "Save")) == "Save", "controls beat containers")
    check(Matcher.decide([c("Open")], want: "Close") == .missing, "no match → missing")
    check(Matcher.decide([c("Open")], want: "   ") == .missing, "blank want → missing")
    check(label(Matcher.decide([c("Start a Jam", "text")], want: "start a jam")) == "Start a Jam", "OCR candidates match too")
}

@MainActor func machineChecks() {
    // Every listed transition lands where the table says; every unlisted one is ignored.
    for state in StepState.allCases {
        for event in StepEvent.allCases {
            if state.isTerminal { continue }  // terminal states are covered below
            var m = StepMachine()
            if state == .showing { m.apply(.found) }
            let expected = StepMachine.table[state]?[event]
            let changed = m.apply(event)
            check(changed == (expected != nil) && m.state == (expected ?? state), "\(state) + \(event) → \(expected?.rawValue ?? "ignored")")
        }
    }
    // Terminal states absorb everything (first terminal transition wins).
    for first in [StepEvent.postcondition, .cardDone, .wrongLimit, .stall, .skip, .userEnd, .clientCancel, .timeout] {
        var m = StepMachine()
        m.apply(.found)
        m.apply(first)
        let o = m.outcome
        for e in StepEvent.allCases { check(!m.apply(e), "terminal after \(first) ignores \(e)") }
        check(m.outcome == o, "outcome fixed after \(first)")
    }
    // The race: card Done and the postcondition, both orders → exactly one result.
    var a = StepMachine(); a.apply(.found); a.apply(.postcondition); a.apply(.cardDone)
    check(a.outcome == StepOutcome(status: "done", verified: true, userReason: nil), "postcondition first → verified")
    var b = StepMachine(); b.apply(.found); b.apply(.cardDone); b.apply(.postcondition)
    check(b.outcome == StepOutcome(status: "done", verified: false, userReason: nil), "card first → unverified, not flipped")

    var r = StepMachine(); r.apply(.none)
    check(r.outcome?.status == "target_not_found", "no target → target_not_found")
    var s = StepMachine(); s.apply(.found); s.apply(.stall)
    check(s.outcome == StepOutcome(status: "stuck", verified: nil, userReason: "stalled"), "stall → stuck(stalled)")
    var t = StepMachine(); t.apply(.found); t.apply(.clientCancel)
    check(t.outcome?.userReason == "ended_by_client", "Esc → ended_by_client (step only)")

    // Card buttons come from one enum, each mapping to a distinct event.
    check(UserAction.allCases.map(\.title) == ["Done", "I can't find it", "It's not there", "Skip", "End guide"], "5 card buttons")
    check(Set(UserAction.allCases.map(\.event)).count == UserAction.allCases.count, "each button has its own event")
    check(UserAction.allCases.filter(\.primary).count == 2, "two primary buttons, rest behind ⋯")
    for u in UserAction.allCases {
        var m = StepMachine(); m.apply(.found); m.apply(u.event)
        check(m.state.isTerminal, "button \(u.rawValue) ends the step")
    }
}

final class FakeFiles: FileProbe {
    var dirs: [String: [String]] = [:]
    var times: [String: Date] = [:]
    func list(_ dir: String) -> [String] { dirs[dir] ?? [] }
    func exists(_ path: String) -> Bool { let u = URL(fileURLWithPath: path); return list(u.deletingLastPathComponent().path).contains(u.lastPathComponent) }
    func modified(_ path: String) -> Date? { times[path] }
}

@MainActor func postconditionChecks() {
    let now = Date()
    let fs = FakeFiles()
    fs.dirs = ["/Applications": ["Rectangle.app"], "/h/Applications": [], "/h/Downloads": ["Rectangle0.86.dmg", "Big.dmg.crdownload", "old.dmg"],
               "/Volumes": ["Rectangle0.86", "Rectangle Pro", "Macintosh HD"], "/h": ["notes.txt"]]
    fs.times = ["/h/Downloads/Rectangle0.86.dmg": now, "/h/Downloads/old.dmg": now.addingTimeInterval(-3600),
                "/h/Downloads/Big.dmg.crdownload": now]
    var f = Facts()
    f.home = "/h"; f.files = fs; f.since = now.addingTimeInterval(-60)
    f.texts = ["Open Anyway", "Cancel"]
    f.frontmost = ("Finder", "com.apple.finder")
    f.running = [("Spotify", "com.spotify.client")]
    f.axValues = ["Name": "Ada"]
    f.windowTitle = "Settings — Privacy & Security"

    func ev(_ d: [String: Any]) -> CheckResult? { (try? Postcondition.parse(d).get()).map { Checks.evaluate($0, f) } }
    check(ev(["kind": "text_visible", "value": "open anyway"])?.pass == true, "text_visible matches OCR text")
    check(ev(["kind": "text_visible", "value": "Delete"])?.pass == false, "text_visible absent")
    check(ev(["kind": "app_frontmost", "value": "Finder"])?.pass == true, "app_frontmost by name")
    check(ev(["kind": "app_running", "value": "com.spotify.client"])?.pass == true, "app_running by bundle id")
    check(ev(["kind": "app_installed", "value": "Rectangle"]) == .yes("/Applications/Rectangle.app"), "app_installed returns path")
    check(ev(["kind": "download", "value": "Rectangle*.dmg"]) == .yes("/h/Downloads/Rectangle0.86.dmg"), "download finds a finished file")
    check(ev(["kind": "download", "value": "Big*"])?.pass == false, "partial downloads don't count")
    check(ev(["kind": "download", "value": "old.dmg"])?.pass == false, "downloads before the step don't count")
    check(ev(["kind": "volume_mounted", "value": "Rectangle"]) == .yes("/Volumes/Rectangle0.86"), "versioned volume matches")
    check(ev(["kind": "volume_mounted", "value": "Rectangle Pr"])?.pass == false, "volume prefix doesn't match a different name")
    check(ev(["kind": "file_exists", "value": "~/notes.txt"]) == .yes("/h/notes.txt"), "file_exists expands ~")
    check(ev(["kind": "ax_value", "label": "name", "equals": "ada"])?.pass == true, "ax_value")
    check(ev(["kind": "window_title", "contains": "privacy"])?.pass == true, "window_title contains")
    check(ev(["kind": "screen_changed"])?.pass == false, "screen_changed false until it changes")

    if case .failure(let e) = Postcondition.parse(["kind": "nope"]) { check(e.path == "done_when.kind", "unknown kind → field path") }
    else { check(false, "unknown kind must fail") }
    if case .failure(let e) = Postcondition.parse(["kind": "ax_value", "label": "x"]) { check(e.path == "done_when.equals", "missing field named") }
    else { check(false, "ax_value without equals must fail") }
    check((try? Postcondition.parse("x").get()) == nil, "non-object done_when rejected")
    check(Checks.globRegex("a.b*").firstMatch(in: "axb1", range: NSRange(location: 0, length: 4)) == nil, "glob dot is literal")
}

@MainActor func specChecks() {
    let good: [String: Any] = ["say": "Click Open Anyway", "target": ["ax_label": "Open Anyway"],
                               "done_when": ["kind": "app_running", "value": "Rectangle"]]
    if case .success(let s) = StepSpec.parse(good) {
        check(s.stallS == 20 && s.timeoutS == 600 && s.target?.label == "Open Anyway", "defaults and label")
    } else { check(false, "good spec parses") }
    func path(_ a: [String: Any]) -> String? { if case .failure(let e) = StepSpec.parse(a) { return e.path }; return nil }
    check(path(["done_when": ["kind": "screen_changed"]]) == "say", "missing say")
    check(path(good.merging(["target": [:]]) { $1 }) == "target", "empty target")
    check(path(good.merging(["target": ["xy": ["x": 1]]]) { $1 }) == "target.xy", "xy needs snapshot_id")
    check(path(good.merging(["stall_s": 0]) { $1 }) == "stall_s", "stall_s range")
    check(path(good.merging(["capture": ["kind": "secret"]]) { $1 }) == "capture", "capture is not in v1")
    check(path(good.merging(["allow": "Cancel"]) { $1 }) == "allow", "allow must be a list")
    check(path(["say": "x"]) == "done_when", "done_when required")
    if case .failure(let e) = StepSpec.parse(["instruction": "x", "done_when": ["kind": "screen_changed"]]) {
        check(e.path == "instruction" && e.message.contains("did you mean \"say\""), "unknown field named with a hint")
    } else { check(false, "unknown field rejected") }
}

@MainActor func privacyChecks() {
    let secrets = ["sk-ant-api03-AbCdEfGhIjKlMnOpQrStUvWx", "ghp_0123456789abcdefghijABCDEFGHIJ0123", "AKIAIOSFODNN7EXAMPLE",
                   "xoxb-123456789012-abcdefghij", "eyJhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.SflKxwRJSMeKKF2QT4",
                   "api_key = 9f8e7d6c5b4a3f2e", "0123456789abcdef0123456789abcdef", "-----BEGIN RSA PRIVATE KEY-----",
                   "Token: Zx9Q2mN8vB7cX6zL5kJ4hG3f"]
    for s in secrets { check(Redactor.isSecretLike(s), "redacts \(s.prefix(10))…") }
    let plain = ["Open Anyway", "Privacy & Security", "https://github.com/anthropics/claude-code", "Start a Jam",
                 "/Applications/Rectangle.app", "The quick brown fox jumps over the lazy dog"]
    for s in plain { check(!Redactor.isSecretLike(s), "keeps \"\(s)\"") }
    check(Redactor.redact("key sk-proj-abcdefghijklmnopqrstuvwx end") == "key [redacted] end", "redacts in place")
}

@MainActor func timerChecks() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var c = SessionClock(now: t0)
    check(c.expired(now: t0 + 119) == nil && c.expired(now: t0 + 121) == .idle, "idle after 120 s with no step")
    c.stepActive = true
    check(c.expired(now: t0 + 1000) == nil, "idle paused while a step is active")
    c.pendingSince = t0 + 10
    check(c.expired(now: t0 + 189) == nil && c.expired(now: t0 + 191) == .pendingOrphan, "pending orphan after 180 s")
    c.pendingSince = nil
    check(c.expired(now: t0 + 5000) == nil, "wait re-attached: no expiry")

    var s = StepClock(started: t0, stallS: 20, timeoutS: 600)
    check(s.due(now: t0 + 19) == nil && s.due(now: t0 + 20) == .stall, "stall at stall_s")
    s.progress(now: t0 + 15)
    check(s.due(now: t0 + 30) == nil && s.due(now: t0 + 35) == .stall, "progress resets the stall clock")
    let tie = StepClock(started: t0, stallS: 600, timeoutS: 600)
    check(tie.due(now: t0 + 600) == .timeout, "timeout wins a tie with stall")
}
