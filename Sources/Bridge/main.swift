// ots-mcp: the stdio bridge. Agents that launch MCP servers as commands (Claude desktop app, Claude Code,
// Cursor, Codex…) talk newline-delimited JSON-RPC on stdin/stdout; this relays each message to the app's
// loopback endpoint. It makes every client sturdier than a raw URL:
//   - opens OverTheShoulder if it isn't running (no "tools missing" because the app was closed);
//   - reads the token from its 0600 file on every request (a token change never breaks a client);
//   - re-initializes transparently if the app restarted (unknown session → 404).
// Requests run concurrently (a blocking guide_step must not hold up a notifications/cancelled).
import Foundation

let port = ProcessInfo.processInfo.environment["OTS_PORT"].flatMap(Int.init) ?? 47823
let endpoint = URL(string: "http://127.0.0.1:\(port)/mcp")!
let tokenFile = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("OverTheShoulder/token")
let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 180  // guide_step blocks ≤25 s; leave plenty of room
    c.timeoutIntervalForResource = 600
    return URLSession(configuration: c)
}()

let state = DispatchQueue(label: "bridge.state")
var sessionID: String?
var initializeMessage: Data?      // replayed if the app restarts
let initialized = DispatchSemaphore(value: 0)  // other messages wait for the first initialize to finish
var initSeen = false
let launchLock = NSLock()         // one "open the app" at a time
let out = DispatchQueue(label: "bridge.stdout")

func log(_ s: String) { FileHandle.standardError.write(Data("ots-mcp: \(s)\n".utf8)) }

func emit(_ data: Data) {
    out.sync {
        var line = data.filter { $0 != 0x0A && $0 != 0x0D }  // one message per line
        line.append(0x0A)
        FileHandle.standardOutput.write(line)
    }
}

func token() -> String? {
    (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// One synchronous POST. Returns (status, body, Mcp-Session-Id header).
func post(_ body: Data) -> (Int, Data, String?)? {
    var req = URLRequest(url: endpoint)
    req.httpMethod = "POST"
    req.httpBody = body
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
    if let t = token() { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
    if let sid = state.sync(execute: { sessionID }) { req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
    let done = DispatchSemaphore(value: 0)
    var result: (Int, Data, String?)?
    session.dataTask(with: req) { data, resp, _ in
        if let h = resp as? HTTPURLResponse {
            result = (h.statusCode, data ?? Data(), h.value(forHTTPHeaderField: "Mcp-Session-Id"))
        }
        done.signal()
    }.resume()
    done.wait()
    return result
}

/// Opens the app (in the background) and waits up to 15 s for its endpoint.
func launchApp() -> Bool {
    launchLock.lock()
    defer { launchLock.unlock() }
    if post(Data(#"{"jsonrpc":"2.0","method":"notifications/ping"}"#.utf8)) != nil { return true }  // someone else opened it
    log("OverTheShoulder isn't running; opening it")
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", "-b", "dev.overtheshoulder.app"]
    try? p.run()
    p.waitUntilExit()
    for _ in 0..<30 {
        Thread.sleep(forTimeInterval: 0.5)
        if post(Data(#"{"jsonrpc":"2.0","method":"notifications/ping"}"#.utf8)) != nil { return true }
    }
    return false
}

/// Re-establishes the MCP session after the app restarted.
func reinitialize() -> Bool {
    guard let initMsg = state.sync(execute: { initializeMessage }) else { return false }
    state.sync { sessionID = nil }
    guard let (status, _, sid) = post(initMsg), status == 200, let sid else { return false }
    state.sync { sessionID = sid }
    _ = post(Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8))
    log("reconnected to OverTheShoulder (new session)")
    return true
}

func errorReply(_ id: Any?, _ message: String) -> Data {
    let obj: [String: Any] = ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": -32000, "message": message]]
    return (try? JSONSerialization.data(withJSONObject: obj)) ?? Data()
}

func handle(_ line: Data) {
    let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    let id = msg?["id"]
    let isRequest = id != nil && msg?["method"] != nil
    let isInit = msg?["method"] as? String == "initialize"
    if isInit {
        state.sync { initializeMessage = line; sessionID = nil }
        defer { initialized.signal() }  // released below, once the reply is handled
        relay(line, msg: msg, id: id, isRequest: isRequest)
        return
    }
    // Everything after the handshake waits (≤20 s) until the session exists.
    if state.sync(execute: { sessionID == nil }), initialized.wait(timeout: .now() + 20) == .success { initialized.signal() }
    relay(line, msg: msg, id: id, isRequest: isRequest)
}

func relay(_ line: Data, msg: [String: Any]?, id: Any?, isRequest: Bool) {
    var attempt = post(line)
    if attempt == nil {  // connection refused: the app isn't running
        if launchApp(), msg?["method"] as? String != "initialize" { _ = reinitialize() }
        attempt = post(line)
    }
    if let (status, _, _) = attempt, status == 404, msg?["method"] as? String != "initialize", reinitialize() {
        attempt = post(line)  // the app restarted and forgot our session
    }
    guard let (status, body, sid) = attempt else {
        if isRequest { emit(errorReply(id, "OverTheShoulder is not running and could not be opened. Open it from Applications.")) }
        return
    }
    if let sid, msg?["method"] as? String == "initialize" { state.sync { sessionID = sid } }
    switch status {
    case 200 where !body.isEmpty: emit(body)
    case 202, 200: break  // notifications and client responses get no reply
    case 401: if isRequest { emit(errorReply(id, "OverTheShoulder rejected the token. Reinstall or open the app once to recreate it.")) }
    default:
        if isRequest {
            // JSON-RPC errors from the app come back as JSON bodies; pass those through, else explain.
            if (try? JSONSerialization.jsonObject(with: body)) is [String: Any] { emit(body) }
            else { emit(errorReply(id, "OverTheShoulder answered HTTP \(status): \(String(decoding: body.prefix(200), as: UTF8.self))")) }
        }
    }
}

// Read stdin line by line; each message is handled on its own so long calls don't block cancels.
let work = DispatchQueue(label: "bridge.work", attributes: .concurrent)
let group = DispatchGroup()
while let line = readLine(strippingNewline: true) {
    let data = Data(line.utf8)
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
    group.enter()
    work.async {
        handle(data)
        group.leave()
    }
}
group.wait()  // stdin closed: finish in-flight replies,
// then end our MCP session so a guide we started never stays locked after the agent quits.
if let sid = state.sync(execute: { sessionID }) {
    var req = URLRequest(url: endpoint)
    req.httpMethod = "DELETE"
    req.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id")
    if let t = token() { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
    let done = DispatchSemaphore(value: 0)
    session.dataTask(with: req) { _, _, _ in done.signal() }.resume()
    _ = done.wait(timeout: .now() + 3)
}
