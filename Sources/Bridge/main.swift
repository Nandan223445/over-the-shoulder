// ots-mcp: the stdio bridge. Agents that launch MCP servers as commands (Claude desktop app, Claude Code,
// Cursor, Codex…) talk newline-delimited JSON-RPC on stdin/stdout; this relays each message to the app's
// loopback endpoint. It makes every client sturdier than a raw URL:
//   - opens OverTheShoulder if it isn't running (no "tools missing" because the app was closed);
//   - reads the token from its 0600 file on every request (a token change never breaks a client);
//   - re-initializes once, transparently, if the app restarted (unknown session → 404);
//   - ends its session when the agent quits (EOF or SIGTERM/SIGINT/SIGHUP), releasing any guide it owns.
// Safety (review): the token is only sent after checking that whatever listens on the port is the real
// OverTheShoulder running as this user — another account can't squat the port and collect it. A request is
// only re-sent when the connection was refused (never after a timeout, which could run a step twice).
import Darwin
import Foundation

let port = ProcessInfo.processInfo.environment["OTS_PORT"].flatMap(Int.init) ?? 47823
let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")!
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("OverTheShoulder")
let tokenFile = support.appendingPathComponent("token")
let installingFlag = support.appendingPathComponent("installing")   // written by install.sh while it rebuilds
let appExecutableSuffix = "/OverTheShoulder.app/Contents/MacOS/OverTheShoulder"
let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 180  // guide_step blocks ≤25 s; leave plenty of room
    c.timeoutIntervalForResource = 600
    return URLSession(configuration: c)
}()

let state = NSLock()
var sessionID: String?
var initializeMessage: Data?      // replayed if the app restarts
var verifiedPID: pid_t?           // the listener we checked; re-checked when it changes
let initialized = DispatchSemaphore(value: 0)  // messages wait for the first initialize to finish
let launchLock = NSLock()         // one "open the app" at a time
let reinitLock = NSLock()         // one re-initialize at a time
let inFlight = DispatchSemaphore(value: 16)    // bound concurrent relays (each holds a thread while waiting)
let out = NSLock()
var signalSources: [DispatchSourceSignal] = []

func locked<T>(_ l: NSLock, _ body: () -> T) -> T { l.lock(); defer { l.unlock() }; return body() }
func log(_ s: String) { FileHandle.standardError.write(Data("ots-mcp: \(s)\n".utf8)) }

func emit(_ data: Data) {
    locked(out) {
        var line = data.filter { $0 != 0x0A && $0 != 0x0D }  // one message per line
        line.append(0x0A)
        FileHandle.standardOutput.write(line)
    }
}

func token() -> String? {
    (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

// MARK: who is listening?

/// The PID listening on our port (via lsof), or nil.
func listenerPID() -> pid_t? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    p.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-t"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    p.waitUntilExit()
    let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return text.split(separator: "\n").first.flatMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
}

/// True when the listener is OverTheShoulder's own executable, running as this user.
func listenerIsOurs() -> Bool {
    guard let pid = listenerPID() else { return false }
    if locked(state, { verifiedPID }) == pid { return true }
    var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
    guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return false }
    let path = String(cString: buf)
    var info = proc_bsdinfo()
    let ok = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0
    guard ok, info.pbi_uid == getuid(), path.hasSuffix(appExecutableSuffix) else {
        log("port \(port) is held by another program (\(path)); not sending the token")
        return false
    }
    locked(state) { verifiedPID = pid }
    return true
}

// MARK: HTTP

enum Outcome {
    case reply(status: Int, body: Data, session: String?)
    case refused            // nothing listening: safe to open the app and retry
    case failed(String)     // timeout or dropped connection: never retried (the server may have acted)
    case notOurs            // something else holds the port
}

func post(_ body: Data) -> Outcome {
    guard listenerIsOurs() else { return listenerPID() == nil ? .refused : .notOurs }
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.httpBody = body
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    if let t = token() { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
    if let sid = locked(state, { sessionID }) { req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
    let done = DispatchSemaphore(value: 0)
    var result = Outcome.failed("no response")
    session.dataTask(with: req) { data, resp, error in
        if let h = resp as? HTTPURLResponse {
            result = .reply(status: h.statusCode, body: data ?? Data(), session: h.value(forHTTPHeaderField: "Mcp-Session-Id"))
        } else if let e = error as? URLError, e.code == .cannotConnectToHost {
            result = .refused
        } else {
            result = .failed(error?.localizedDescription ?? "no response")
        }
        done.signal()
    }.resume()
    done.wait()
    return result
}

/// Opens the app (in the background) and waits up to 15 s for it to listen. Not while install.sh rebuilds it.
func launchApp() -> Bool {
    locked(launchLock) {
        if listenerPID() != nil { return true }  // someone else opened it
        if let m = (try? FileManager.default.attributesOfItem(atPath: installingFlag.path))?[.modificationDate] as? Date,
           Date().timeIntervalSince(m) < 900 {
            log("OverTheShoulder is being reinstalled; not opening the old copy")
            return false
        }
        log("OverTheShoulder isn't running; opening it")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g", "-b", "dev.overtheshoulder.app"]
        try? p.run()
        p.waitUntilExit()
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.5)
            if listenerPID() != nil { return true }
        }
        return false
    }
}

/// Re-establishes the MCP session after the app restarted. Concurrent callers share one attempt:
/// whoever finds the session already replaced just retries with it.
func reinitialize(staleSession: String?) -> Bool {
    locked(reinitLock) {
        if let now = locked(state, { sessionID }), now != staleSession { return true }
        guard let initMsg = locked(state, { initializeMessage }) else { return false }
        locked(state) { sessionID = nil }
        guard case .reply(200, _, let sid?) = post(initMsg) else { return false }
        locked(state) { sessionID = sid }
        _ = post(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
        log("reconnected to OverTheShoulder (new session)")
        return true
    }
}

func errorReply(_ id: Any?, _ message: String) -> Data {
    let obj: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": -32000, "message": message]]
    return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
}

func endSession() {
    guard let sid = locked(state, { sessionID }), listenerIsOurs() else { return }
    var req = URLRequest(url: endpoint)
    req.httpMethod = "DELETE"
    req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id")
    if let t = token() { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
    let done = DispatchSemaphore(value: 0)
    session.dataTask(with: req) { _, _, _ in done.signal() }.resume()
    _ = done.wait(timeout: .now() + 3)
}

// MARK: relay

func handle(_ line: Data) {
    let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    let id = msg?["id"]
    let isRequest = id != nil && msg?["method"] != nil
    if msg?["method"] as? String == "initialize" {
        locked(state) { initializeMessage = line; sessionID = nil }
        relay(line, msg: msg, id: id, isRequest: isRequest)
        initialized.signal()
        return
    }
    // Everything after the handshake waits (≤20 s) until the session exists.
    if locked(state, { sessionID == nil }), initialized.wait(timeout: .now() + 20) == .success { initialized.signal() }
    relay(line, msg: msg, id: id, isRequest: isRequest)
}

func relay(_ line: Data, msg: [String: Any]?, id: Any?, isRequest: Bool) {
    let isInit = msg?["method"] as? String == "initialize"
    let sentWith = locked(state, { sessionID })
    var outcome = post(line)
    if case .refused = outcome, launchApp() {  // the app wasn't running: safe to send again
        if !isInit { _ = reinitialize(staleSession: sentWith) }
        outcome = post(line)
    }
    if case .reply(404, _, _) = outcome, !isInit, reinitialize(staleSession: sentWith) {
        outcome = post(line)  // the app restarted and forgot our session
    }
    switch outcome {
    case .refused:
        if isRequest { emit(errorReply(id, "OverTheShoulder is not running and could not be opened. Open it from Applications.")) }
    case .notOurs:
        if isRequest { emit(errorReply(id, "Another program is using OverTheShoulder's port \(port). Quit it, then open OverTheShoulder.")) }
    case .failed(let why):
        if isRequest { emit(errorReply(id, "Lost the connection to OverTheShoulder (\(why)). The step may still be on screen; call wait or look.")) }
    case .reply(let status, let body, let sid):
        if let sid, isInit { locked(state) { sessionID = sid } }
        switch status {
        case 200 where !body.isEmpty: emit(body)
        case 200, 202:
            if isRequest { emit(errorReply(id, "OverTheShoulder sent an empty reply.")) }  // never leave a request hanging
        case 401:
            if isRequest { emit(errorReply(id, "OverTheShoulder rejected the token. Run ./install.sh again or reopen the app.")) }
        default:
            guard isRequest else { break }
            // JSON-RPC errors come back as JSON bodies; pass those through, else explain.
            if (try? JSONSerialization.jsonObject(with: body)) is [String: Any] { emit(body) }
            else { emit(errorReply(id, "OverTheShoulder answered HTTP \(status): \(String(decoding: body.prefix(200), as: UTF8.self))")) }
        }
    }
}

// MARK: lifecycle

// Agents usually stop servers with SIGTERM (not EOF): end our session either way, then exit.
for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .global())
    src.setEventHandler { endSession(); exit(0) }
    src.resume()
    signalSources.append(src)
}

let work = DispatchQueue(label: "bridge.work", attributes: .concurrent)
while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    let data = Data(line.utf8)
    inFlight.wait()
    work.async {
        handle(data)
        inFlight.signal()
    }
}
// stdin closed: finish the replies already in progress (the client may still be reading), then release
// our session and any guide it owns. (An agent that quits sends SIGTERM, handled above without waiting.)
for _ in 0..<16 { inFlight.wait() }
endSession()
exit(0)
