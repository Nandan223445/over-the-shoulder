// A tiny test runner: the Command Line Tools ship neither XCTest nor Swift Testing's macros.
// `swift run CoreChecks` exits non-zero on the first failing group.
import Core
import CoreGraphics
import Foundation

var failures = 0
@MainActor func check(_ ok: Bool, _ what: String, file: String = #fileID, line: Int = #line) {
    if !ok { failures += 1; print("FAIL \(file):\(line) \(what)") }
}

check(OTS.version.split(separator: ".").count == 3, "version is semver")

// TokenStore: creates once, survives reload, file is 0600, rejects loose perms and junk.
do {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ots-checks-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = TokenStore(file: dir.appendingPathComponent("sub/token"))
    let a = try store.load()
    check(a.count == 64 && a.allSatisfy(\.isHexDigit), "token is 64 hex chars")
    check(try store.load() == a, "token survives reload")
    let mode = (try FileManager.default.attributesOfItem(atPath: store.file.path)[.posixPermissions] as! NSNumber).intValue
    check(mode == 0o600, "token file is 0600 (got \(String(mode, radix: 8)))")
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.file.path)
    let b = try store.load()
    check(b != a, "world-readable token is replaced")
    try "junk".write(to: store.file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: store.file.path)
    check(try store.load() != "junk", "malformed token is replaced")
    check(try store.loadReportingReset().reset == false, "good token file → no reset notice")
    let dirMode = (try FileManager.default.attributesOfItem(atPath: store.file.deletingLastPathComponent().path)[.posixPermissions] as! NSNumber).intValue
    check(dirMode == 0o700, "token directory is 0700 (got \(String(dirMode, radix: 8)))")
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: store.file.path)
    check(try store.loadReportingReset().reset == true, "unsafe token file → reset notice")
    let fresh = TokenStore(file: dir.appendingPathComponent("fresh/token"))
    check(try fresh.loadReportingReset().reset == false, "first install → no reset notice")
    check(store.peek() != nil && TokenStore(file: dir.appendingPathComponent("none/token")).peek() == nil, "peek never creates a token")
    let c = try store.load(); let d = try store.rotate()
    let e = try store.load()
    check(c != d && e == d, "rotate replaces the token")
} catch {
    check(false, "TokenStore threw \(error)")
}


// HTTPParser (EO8)
func raw(_ s: String) -> Data { Data(s.replacingOccurrences(of: "\n", with: "\r\n").utf8) }
func status(_ r: ParseResult) -> Int? { if case .reject(let s, _) = r { return s }; return nil }
do {
    let ok = raw("POST /mcp HTTP/1.1\nHost: 127.0.0.1:47823\nContent-Length: 2\n\n{}")
    if case .request(let r, let n) = HTTPParser.parse(ok) {
        check(r.method == "POST" && r.body == Data("{}".utf8) && n == ok.count, "parses a POST with body")
    } else { check(false, "parses a POST with body") }
    if case .incomplete = HTTPParser.parse(ok.prefix(ok.count - 1)) {} else { check(false, "partial body is incomplete") }
    if case .incomplete = HTTPParser.parse(raw("POST /mcp HTTP/1.1\nHost: x")) {} else { check(false, "partial headers are incomplete") }
    if case .request(_, let n) = HTTPParser.parse(ok + ok) { check(n == ok.count, "stops at Content-Length (pipelined bytes left)") }
    else { check(false, "pipelined input parses its first request") }
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nHost: a\nHost: b\nContent-Length: 0\n\n"))) == 400, "duplicate Host → 400")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nAuthorization: Bearer a\nAuthorization: Bearer b\nContent-Length: 0\n\n"))) == 400, "duplicate Authorization → 400")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nNoColonHere\nContent-Length: 0\n\n"))) == 400, "header without a colon → 400")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nHost: h\n\n"))) == 411, "POST without Content-Length → 411")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nTransfer-Encoding: chunked\n\n"))) == 411, "chunked → 411")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nContent-Length: 1048577\n\n"))) == 413, "body over 1 MB → 413")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nExpect: 100-continue\nContent-Length: 2\n\n"))) == 417, "Expect → 417")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nContent-Length: 2\nContent-Length: 3\n\n{}"))) == 400, "duplicate Content-Length → 400")
    check(status(HTTPParser.parse(raw("POST /mcp HTTP/1.1\nContent-Length: -1\n\n"))) == 400, "negative Content-Length → 400")
    check(status(HTTPParser.parse(raw("GARBAGE\n\n"))) == 400, "bad request line → 400")
    check(status(HTTPParser.parse(Data(repeating: 65, count: HTTPParser.maxHeaderBytes + 1))) == 431, "huge headers → 431")
}

// HTTPGuard: path, Host, Origin, token, method
do {
    let g = HTTPGuard(port: 47823, token: "secret")
    func req(_ m: String = "POST", _ path: String = "/mcp", _ h: [String: String] = [:]) -> HTTPRequest {
        HTTPRequest(method: m, target: path, headers: ["Host": "127.0.0.1:47823", "Authorization": "Bearer secret"].merging(h) { $1 })
    }
    check(g.check(req()) == nil, "good request passes")
    check(g.check(req("POST", "/mcp", ["Host": "localhost:47823"])) == nil, "localhost Host passes")
    check(g.check(req("DELETE")) == nil, "DELETE passes")
    check(g.check(req("POST", "/other"))?.status == 404, "other path → 404")
    check(g.check(req("POST", "/mcp", ["Host": "evil.com:47823"]))?.status == 403, "foreign Host → 403 (DNS rebinding)")
    check(g.check(req("POST", "/mcp", ["Origin": "https://evil.com"]))?.status == 403, "Origin → 403")
    check(g.check(req("POST", "/mcp", ["Origin": "null"]))?.status == 403, "Origin null → 403")
    check(g.check(req("POST", "/mcp", ["Authorization": "Bearer nope"]))?.status == 401, "wrong token → 401")
    check(g.check(req("POST", "/mcp", ["Authorization": "Bearer secretX"]))?.status == 401, "token prefix match → 401")
    check(g.check(HTTPRequest(method: "POST", target: "/mcp", headers: ["Host": "127.0.0.1:47823"]))?.status == 401, "no token → 401")
    check(g.check(req("GET"))?.status == 405, "GET → 405")
    check(g.check(HTTPRequest(method: "POST", target: "/mcp", headers: ["Authorization": "Bearer secret"]))?.status == 403, "missing Host → 403")
}

// MCPCore: initialize, session, notifications, tools
do {
    let core = MCPCore(tools: ToolCatalog.definitions(), name: "t", version: "0", instructions: "i")
    func post(_ body: String, sid: String? = nil) -> MCPAction {
        var h = ["Content-Type": "application/json"]
        if let sid { h["Mcp-Session-Id"] = sid }
        return core.handle(HTTPRequest(method: "POST", target: "/mcp", headers: h, body: Data(body.utf8)))
    }
    func resp(_ a: MCPAction) -> HTTPResponse? { if case .respond(let r) = a { return r }; return nil }
    func json(_ r: HTTPResponse?) -> [String: Any] { (try? JSONSerialization.jsonObject(with: r?.body ?? Data())) as? [String: Any] ?? [:] }

    let initR = resp(post(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}"#))
    let sid = initR?.headers.first { $0.0 == "Mcp-Session-Id" }?.1
    check(sid != nil, "initialize returns Mcp-Session-Id")
    check((json(initR)["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-06-18", "echoes a supported version")
    let odd = resp(post(#"{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#))
    check((json(odd)["result"] as? [String: Any])?["protocolVersion"] as? String == MCPCore.supportedVersions[0], "unknown version → our latest")

    check(resp(post(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#))?.status == 400, "missing session → 400")
    check(resp(post(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#, sid: "nope"))?.status == 404, "unknown session → 404")
    let list = json(resp(post(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#, sid: sid)))
    let names = ((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
    check(names == ["start_guide", "guide_step", "wait", "look", "end_guide"], "lists exactly the 5 tools (got \(names))")
    check(resp(post(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#, sid: sid))?.status == 202, "notification → 202")
    if case .cancelled(let rid, _, let r) = post(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}"#, sid: sid) {
        check(rid == .int(7) && r.status == 202, "cancel carries request id, 202")
    } else { check(false, "notifications/cancelled → .cancelled") }
    if case .callTool(let id, let name, let args, _) = post(#"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"start_guide","arguments":{"goal":"x"}}}"#, sid: sid) {
        check(id == .string("a") && name == "start_guide" && args["goal"] as? String == "x", "tools/call dispatches")
    } else { check(false, "tools/call dispatches") }
    let unknown = json(resp(post(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf"}}"#, sid: sid)))
    check((unknown["error"] as? [String: Any])?["code"] as? Int == -32602, "unknown tool → -32602")
    let nonObject = json(resp(post(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"look","arguments":[1]}}"#, sid: sid)))
    check((nonObject["error"] as? [String: Any])?["code"] as? Int == -32602, "non-object arguments → -32602")
    check(resp(post(#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#, sid: sid))?.status == 400, "batch → 400")
    check(resp(post("{not json", sid: sid))?.status == 400, "parse error → 400")
    check(resp(post(#"{"jsonrpc":"2.0","id":6,"method":"nope"}"#, sid: sid)).map { json($0)["error"] != nil } == true, "unknown method → error")
    let wrongType = core.handle(HTTPRequest(method: "POST", target: "/mcp", headers: ["Content-Type": "text/plain", "Mcp-Session-Id": sid ?? ""], body: Data("{}".utf8)))
    check(resp(wrongType)?.status == 415, "non-JSON content type → 415")
    if case .sessionEnded = core.handle(HTTPRequest(method: "DELETE", target: "/mcp", headers: ["Mcp-Session-Id": sid ?? ""])) {} else { check(false, "DELETE ends session") }
    check(resp(post(#"{"jsonrpc":"2.0","id":8,"method":"ping"}"#, sid: sid))?.status == 404, "deleted session → 404")
    check(ToolCatalog.definitions(includeSpike: true).count == 6, "spike tool only when asked")

    // Session cap: the 33rd initialize evicts the oldest, not the newest.
    let capped = MCPCore(tools: ToolCatalog.definitions(), name: "t", version: "0", instructions: "i")
    var ids: [String] = []
    for i in 0...MCPCore.maxSessions {
        if case .respond(let r) = capped.handle(HTTPRequest(method: "POST", target: "/mcp", headers: ["Content-Type": "application/json"],
                                                            body: Data(#"{"jsonrpc":"2.0","id":\#(i),"method":"initialize"}"#.utf8))),
           let id = r.headers.first(where: { $0.0 == "Mcp-Session-Id" })?.1 { ids.append(id) }
    }
    check(ids.count == MCPCore.maxSessions + 1 && !capped.sessions.contains(ids[0]) && capped.sessions.contains(ids.last!), "least recently used session evicted at the cap")
    // A session that stays busy survives the cap even though it is the oldest.
    let lru = MCPCore(tools: ToolCatalog.definitions(), name: "t", version: "0", instructions: "i")
    func initOne(_ c: MCPCore, _ i: Int) -> String? {
        if case .respond(let r) = c.handle(HTTPRequest(method: "POST", target: "/mcp", headers: ["Content-Type": "application/json"],
                                                       body: Data(#"{"jsonrpc":"2.0","id":\#(i),"method":"initialize"}"#.utf8))) {
            return r.headers.first(where: { $0.0 == "Mcp-Session-Id" })?.1
        }
        return nil
    }
    let busy = initOne(lru, 0)!
    for i in 1...(MCPCore.maxSessions + 5) {
        _ = initOne(lru, i)
        _ = lru.handle(HTTPRequest(method: "POST", target: "/mcp", headers: ["Content-Type": "application/json", "Mcp-Session-Id": busy],
                                   body: Data(#"{"jsonrpc":"2.0","id":99,"method":"ping"}"#.utf8)))
    }
    check(lru.sessions.contains(busy), "a busy session is never evicted")
}


// Snapshot geometry + text matching (R1-10)
do {
    let m = SnapshotMapping(displayID: 1, origin: CGPoint(x: 100, y: 50), scale: 0.5, width: 640, height: 400)
    check(m.toScreen(x: 0, y: 0) == CGPoint(x: 100, y: 50), "pixel 0,0 → display origin")
    check(m.toScreen(x: 320, y: 200) == CGPoint(x: 740, y: 450), "pixel → point divides by scale")
    check(m.toScreen(x: 640, y: 10) == nil && m.toScreen(x: -1, y: 0) == nil, "out-of-image pixel → nil")
    check(m.toImage(CGRect(x: 740, y: 450, width: 20, height: 10)) == CGRect(x: 320, y: 200, width: 10, height: 5), "screen rect → image rect")
    let tb = TextBox(text: "x", normalized: CGRect(x: 0.5, y: 0.0, width: 0.25, height: 0.1), imageWidth: 400, imageHeight: 200, confidence: 1)
    check(tb.rect == CGRect(x: 200, y: 180, width: 100, height: 20), "Vision box flips to top-left pixels (got \(tb.rect))")
    let boxes = [TextBox(text: "Start a Jam now", rect: .zero, confidence: 1), TextBox(text: "start  a jam", rect: .zero, confidence: 1),
                 TextBox(text: "Jam", rect: .zero, confidence: 1)]
    check(TextMatch.find("Start a Jam", in: boxes).map(\.text) == ["start  a jam", "Start a Jam now"], "exact match ranks before contains")
    check(TextMatch.find("  ", in: boxes).isEmpty, "blank query finds nothing")
    check(!Staleness.isStale(created: Date().addingTimeInterval(-29)) && Staleness.isStale(created: Date().addingTimeInterval(-31)), "30 s staleness")
}

logicChecks()

print(failures == 0 ? "CoreChecks: all passed" : "CoreChecks: \(failures) failed")
if failures > 0 { fatalError("CoreChecks failed") }
