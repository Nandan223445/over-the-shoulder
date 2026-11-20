// The MCP Streamable-HTTP subset (A2, E-N1): POST JSON-RPC, application/json responses only
// (no SSE), Mcp-Session-Id from initialize, notifications → 202, DELETE ends the session.
// JSON-RPC types stop here: tools get a name + arguments dictionary.
import Foundation

public enum RPCId: Hashable, Sendable, CustomStringConvertible {
    case int(Int)
    case string(String)

    public init?(_ any: Any?) {
        if let s = any as? String { self = .string(s); return }
        if let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == Double(n.intValue) {
            self = .int(n.intValue); return
        }
        return nil
    }

    public var json: Any {
        switch self {
        case .int(let i): i
        case .string(let s): s
        }
    }

    public var description: String {
        switch self {
        case .int(let i): "\(i)"
        case .string(let s): s
        }
    }
}

public enum MCPAction {
    case respond(HTTPResponse)
    case callTool(id: RPCId, name: String, arguments: [String: Any], session: String)
    case cancelled(requestId: RPCId, session: String, response: HTTPResponse)
    case sessionEnded(session: String, response: HTTPResponse)
}

public final class MCPCore {
    public static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    public static let maxSessions = 64

    /// Least recently used first: every request moves its session to the end, so the cap only ever
    /// drops sessions nobody is using (a busy agent mid-guide is never evicted).
    public private(set) var sessions: [String] = []
    let tools: [[String: Any]]
    let toolNames: Set<String>
    let serverName: String
    let serverVersion: String
    let instructions: String

    public init(tools: [[String: Any]], name: String, version: String, instructions: String) {
        self.tools = tools
        self.toolNames = Set(tools.compactMap { $0["name"] as? String })
        self.serverName = name
        self.serverVersion = version
        self.instructions = instructions
    }

    public func handle(_ req: HTTPRequest) -> MCPAction {
        let sid = req.header("mcp-session-id")
        if req.method == "DELETE" {
            guard let sid, let i = sessions.firstIndex(of: sid) else { return .respond(.text(404, "unknown session")) }
            sessions.remove(at: i)
            return .sessionEnded(session: sid, response: HTTPResponse(status: 200))
        }
        guard (req.header("content-type") ?? "").lowercased().hasPrefix("application/json") else {
            return .respond(.text(415, "Content-Type must be application/json"))
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: req.body) else {
            return .respond(MCPCore.rpcError(nil, -32700, "parse error", http: 400))
        }
        guard let msg = parsed as? [String: Any] else {
            return .respond(MCPCore.rpcError(nil, -32600, "batches are not supported", http: 400))
        }
        guard msg["jsonrpc"] as? String == "2.0" else {
            return .respond(MCPCore.rpcError(RPCId(msg["id"]), -32600, "jsonrpc must be 2.0", http: 400))
        }
        let method = msg["method"] as? String
        let id = RPCId(msg["id"])
        let params = msg["params"] as? [String: Any] ?? [:]

        if method == "initialize" {
            guard let id else { return .respond(MCPCore.rpcError(nil, -32600, "initialize needs an id", http: 400)) }
            return .respond(initialize(id, params))
        }
        guard let sid else { return .respond(MCPCore.rpcError(id, -32600, "missing Mcp-Session-Id", http: 400)) }
        guard let at = sessions.firstIndex(of: sid) else { return .respond(.text(404, "unknown session; initialize again")) }
        sessions.append(sessions.remove(at: at))  // most recently used

        guard let method else { return .respond(HTTPResponse(status: 202)) }  // a response from the client
        guard let id else {  // a notification
            if method == "notifications/cancelled", let rid = RPCId(params["requestId"]) {
                return .cancelled(requestId: rid, session: sid, response: HTTPResponse(status: 202))
            }
            return .respond(HTTPResponse(status: 202))
        }
        switch method {
        case "ping":
            return .respond(MCPCore.result(id, [String: Any]()))
        case "tools/list":
            return .respond(MCPCore.result(id, ["tools": tools]))
        case "tools/call":
            guard let name = params["name"] as? String, toolNames.contains(name) else {
                return .respond(MCPCore.rpcError(id, -32602, "unknown tool"))
            }
            if params["arguments"] != nil, !(params["arguments"] is [String: Any]) {
                return .respond(MCPCore.rpcError(id, -32602, "arguments must be an object"))
            }
            return .callTool(id: id, name: name, arguments: params["arguments"] as? [String: Any] ?? [:], session: sid)
        default:
            return .respond(MCPCore.rpcError(id, -32601, "method not found: \(method)"))
        }
    }

    func initialize(_ id: RPCId, _ params: [String: Any]) -> HTTPResponse {
        let asked = params["protocolVersion"] as? String ?? ""
        let version = MCPCore.supportedVersions.contains(asked) ? asked : MCPCore.supportedVersions[0]
        let sid = UUID().uuidString
        sessions.append(sid)
        if sessions.count > MCPCore.maxSessions { sessions.removeFirst() }
        return MCPCore.result(id, [
            "protocolVersion": version,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": serverName, "version": serverVersion],
            "instructions": instructions,
        ], headers: [("Mcp-Session-Id", sid)])
    }

    // MARK: response builders

    public static func encode(_ obj: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
    }

    public static func result(_ id: RPCId, _ result: Any, headers: [(String, String)] = []) -> HTTPResponse {
        .json(200, encode(["jsonrpc": "2.0", "id": id.json, "result": result]), headers: headers)
    }

    public static func rpcError(_ id: RPCId?, _ code: Int, _ message: String, http: Int = 200) -> HTTPResponse {
        .json(http, encode(["jsonrpc": "2.0", "id": id?.json ?? NSNull(), "error": ["code": code, "message": message]]))
    }

    /// A tool result: the payload as JSON text (what agents read) and as structuredContent.
    public static func toolResult(_ id: RPCId, _ payload: [String: Any], isError: Bool = false, jpeg: Data? = nil) -> HTTPResponse {
        let text = String(decoding: encode(payload), as: UTF8.self)
        var content: [[String: Any]] = []
        if let jpeg { content.append(["type": "image", "data": jpeg.base64EncodedString(), "mimeType": "image/jpeg"]) }
        content.append(["type": "text", "text": text])
        return result(id, ["content": content, "structuredContent": payload, "isError": isError])
    }
}
