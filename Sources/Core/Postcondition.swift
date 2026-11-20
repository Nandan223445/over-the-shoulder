// done_when: the postcondition that proves a step happened (O2). Parsed from the agent's
// arguments with field-path errors, then evaluated against observed facts (fakeable in tests).
import Foundation

public struct ArgError: Error, Equatable, Sendable {
    public let path: String
    public let message: String
    public init(_ path: String, _ message: String) {
        self.path = path
        self.message = message
    }
    public var json: [String: Any] { ["error": "invalid_args", "field": path, "detail": message] }
}

public enum Postcondition: Sendable, Equatable {
    case textVisible(String)
    case appFrontmost(String)
    case appRunning(String)
    case appInstalled(String)
    case fileExists(String)
    case download(String)          // glob in ~/Downloads, finished files only
    case volumeMounted(String)
    case axValue(label: String, equals: String)
    case windowTitle(contains: String)
    case screenChanged

    public static func parse(_ any: Any?) -> Result<Postcondition, ArgError> {
        guard let d = any as? [String: Any] else { return .failure(ArgError("done_when", "must be an object with a kind")) }
        guard let kind = d["kind"] as? String else { return .failure(ArgError("done_when.kind", "required")) }
        func need(_ key: String) -> Result<String, ArgError> {
            guard let v = (d[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
                return .failure(ArgError("done_when.\(key)", "required for \(kind)"))
            }
            return .success(v)
        }
        switch kind {
        case "text_visible": return need("value").map(Postcondition.textVisible)
        case "app_frontmost": return need("value").map(Postcondition.appFrontmost)
        case "app_running": return need("value").map(Postcondition.appRunning)
        case "app_installed": return need("value").map(Postcondition.appInstalled)
        case "file_exists": return need("value").map(Postcondition.fileExists)
        case "download": return need("value").map(Postcondition.download)
        case "volume_mounted": return need("value").map(Postcondition.volumeMounted)
        case "window_title": return need("contains").map { Postcondition.windowTitle(contains: $0) }
        case "screen_changed": return .success(.screenChanged)
        case "ax_value":
            return need("label").flatMap { l in need("equals").map { Postcondition.axValue(label: l, equals: $0) } }
        default:
            return .failure(ArgError("done_when.kind", "unknown kind \"\(kind)\"; use one of \(ToolCatalog.postconditions.joined(separator: ", "))"))
        }
    }
}

/// What the watcher observed this tick. Filesystem access goes through `files` so tests can fake it.
public struct Facts {
    public var texts: [String] = []                      // OCR lines from the filtered capture
    public var frontmost: (name: String, bundleID: String)?
    public var running: [(name: String, bundleID: String)] = []
    public var axValues: [String: String] = [:]          // label → value, for ax_value
    public var windowTitle: String?
    public var screenChanged = false
    public var since = Date.distantPast                  // step start; older downloads don't count
    public var home = FileManager.default.homeDirectoryForCurrentUser.path
    public var files: FileProbe = RealFiles()

    public init() {}
}

public protocol FileProbe {
    func list(_ dir: String) -> [String]
    func exists(_ path: String) -> Bool
    func modified(_ path: String) -> Date?
}

public struct RealFiles: FileProbe {
    public init() {}
    public func list(_ dir: String) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] }
    public func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    public func modified(_ path: String) -> Date? {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        return [a?[.creationDate] as? Date, a?[.modificationDate] as? Date].compactMap { $0 }.max()
    }
}

extension Postcondition {
    /// Screen-state checks can be true before the user does anything (the text is already on screen
    /// somewhere, e.g. in the agent's own terminal). Those must become true *during* the step.
    public var isScreenState: Bool {
        switch self {
        case .textVisible, .windowTitle, .axValue, .screenChanged: true
        default: false
        }
    }
}

/// Whether a passing check finishes the step (review decision, 2026-11-18):
///   - false at the step's first check, true now → finish.
///   - screen-state, already true at the first check → finish only after the user acted
///     (their own click/key, then a screen change).
///   - app/file state already true at the first check → finish, flagged `alreadyDone`.
public enum Completion {
    public static func decide(_ p: Postcondition, passNow: Bool, passedAtFirstCheck: Bool, userActed: Bool) -> (finish: Bool, alreadyDone: Bool) {
        guard passNow else { return (false, false) }
        guard passedAtFirstCheck else { return (true, false) }
        if p.isScreenState { return (userActed, false) }
        return (true, true)
    }
}

public struct CheckResult: Equatable, Sendable {
    public let pass: Bool
    public let value: String?
    public static let no = CheckResult(pass: false, value: nil)
    public static func yes(_ v: String? = nil) -> CheckResult { CheckResult(pass: true, value: v) }
}

public enum Checks {
    static let partial = try! NSRegularExpression(pattern: "\\.(crdownload|download|part|partial|tmp)$", options: .caseInsensitive)

    public static func evaluate(_ p: Postcondition, _ f: Facts) -> CheckResult {
        switch p {
        case .textVisible(let t):
            let w = Matcher.norm(t)
            return f.texts.contains { Matcher.norm($0).contains(w) } ? .yes() : .no
        case .appFrontmost(let a):
            guard let fm = f.frontmost else { return .no }
            return sameApp(a, fm) ? .yes(fm.name) : .no
        case .appRunning(let a):
            return f.running.first { sameApp(a, $0) }.map { .yes($0.name) } ?? .no
        case .appInstalled(let a):
            return installed(a, f).map { .yes($0) } ?? .no
        case .fileExists(let path):
            let p = expand(path, home: f.home)
            return f.files.exists(p) ? .yes(p) : .no
        case .download(let glob):
            return download(glob, f).map { .yes($0) } ?? .no
        case .volumeMounted(let name):
            return volume(name, f).map { .yes($0) } ?? .no
        case .axValue(let label, let equals):
            guard let v = f.axValues.first(where: { Matcher.norm($0.key) == Matcher.norm(label) })?.value else { return .no }
            return Matcher.norm(v) == Matcher.norm(equals) ? .yes(v) : .no
        case .windowTitle(let contains):
            guard let t = f.windowTitle else { return .no }
            return Matcher.norm(t).contains(Matcher.norm(contains)) ? .yes(t) : .no
        case .screenChanged:
            return f.screenChanged ? .yes() : .no
        }
    }

    static func sameApp(_ want: String, _ app: (name: String, bundleID: String)) -> Bool {
        let w = Matcher.norm(want).replacingOccurrences(of: ".app", with: "")
        return Matcher.norm(app.name) == w || app.bundleID.lowercased() == w
    }

    static func expand(_ p: String, home: String) -> String { p.hasPrefix("~/") ? home + p.dropFirst() : p }

    static func installed(_ app: String, _ f: Facts) -> String? {
        let want = Matcher.norm(app).replacingOccurrences(of: ".app", with: "") + ".app"
        for dir in ["/Applications", f.home + "/Applications"] {
            if let hit = f.files.list(dir).first(where: { $0.lowercased() == want }) { return dir + "/" + hit }
        }
        return nil
    }

    /// Newest finished download matching the glob, created after the step started (2 s slack).
    static func download(_ glob: String, _ f: Facts) -> String? {
        let dir = f.home + "/Downloads"
        let re = globRegex(glob)
        var best: (String, Date)?
        for name in f.files.list(dir) {
            let r = NSRange(name.startIndex..., in: name)
            guard partial.firstMatch(in: name, range: r) == nil, re.firstMatch(in: name, range: r) != nil else { continue }
            let p = dir + "/" + name
            guard let t = f.files.modified(p), t.addingTimeInterval(2) >= f.since else { continue }
            if best == nil || t > best!.1 { best = (p, t) }
        }
        return best?.0
    }

    /// "Rectangle" matches "Rectangle" and "Rectangle 0.86", not "Rectangle Pro".
    static func volume(_ name: String, _ f: Facts) -> String? {
        let n = Matcher.norm(name)
        let versioned = try! NSRegularExpression(pattern: "^\(NSRegularExpression.escapedPattern(for: n))[ _-]?v?\\d[\\w. -]*$")
        let hit = f.files.list("/Volumes").first { v in
            let l = Matcher.norm(v)
            return l == n || versioned.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
        }
        return hit.map { "/Volumes/" + $0 }
    }

    /// Only * and ? are wildcards; everything else is literal; case-insensitive, whole name.
    public static func globRegex(_ glob: String) -> NSRegularExpression {
        let esc = NSRegularExpression.escapedPattern(for: glob)
            .replacingOccurrences(of: "\\*", with: ".*").replacingOccurrences(of: "\\?", with: ".")
        return try! NSRegularExpression(pattern: "^\(esc)$", options: .caseInsensitive)
    }
}
