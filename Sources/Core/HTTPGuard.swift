// Minimal HTTP/1.1 for the loopback MCP endpoint (EO8):
//   Content-Length required (411 on chunked/missing for POST), 1 MB body cap (413),
//   Expect rejected (417), partial receives accumulate (.incomplete), one request at a time.
// HTTPGuard then enforces path, Host, Origin and the bearer token (DNS-rebinding defense).
import Foundation

public struct HTTPRequest: Sendable {
    public var method: String
    public var target: String
    public var headers: [String: String]  // lowercased names
    public var body: Data

    public init(method: String, target: String, headers: [String: String], body: Data = Data()) {
        self.method = method
        self.target = target
        self.headers = Dictionary(uniqueKeysWithValues: headers.map { ($0.key.lowercased(), $0.value) })
        self.body = body
    }

    public func header(_ name: String) -> String? { headers[name.lowercased()] }
    public var path: String { String(target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "") }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public init(status: Int, headers: [(String, String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func text(_ status: Int, _ message: String, headers: [(String, String)] = []) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8")] + headers, body: Data((message + "\n").utf8))
    }

    public static func json(_ status: Int, _ body: Data, headers: [(String, String)] = []) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "application/json")] + headers, body: body)
    }

    public func serialize(keepAlive: Bool) -> Data {
        var head = "HTTP/1.1 \(status) \(HTTPResponse.reason(status))\r\n"
        for (k, v) in headers { head += "\(k): \(v)\r\n" }
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: \(keepAlive ? "keep-alive" : "close")\r\n\r\n"
        return Data(head.utf8) + body
    }

    static func reason(_ s: Int) -> String {
        switch s {
        case 200: "OK"; case 202: "Accepted"; case 400: "Bad Request"; case 401: "Unauthorized"
        case 403: "Forbidden"; case 404: "Not Found"; case 405: "Method Not Allowed"
        case 411: "Length Required"; case 413: "Content Too Large"; case 415: "Unsupported Media Type"
        case 417: "Expectation Failed"; case 431: "Request Header Fields Too Large"
        default: "Status"
        }
    }
}

public enum ParseResult: Sendable {
    case incomplete
    case request(HTTPRequest, consumed: Int)
    case reject(Int, String)
}

public enum HTTPParser {
    public static let maxHeaderBytes = 16 * 1024
    public static let maxBodyBytes = 1_048_576

    /// Parses one request from the start of `buffer`. Never reads past Content-Length.
    public static func parse(_ buffer: Data) -> ParseResult {
        let buf = Data(buffer)  // rebase indices to 0
        guard let end = buf.range(of: Data("\r\n\r\n".utf8)) else {
            return buf.count > maxHeaderBytes ? .reject(431, "headers too large") : .incomplete
        }
        guard end.lowerBound <= maxHeaderBytes else { return .reject(431, "headers too large") }
        guard let head = String(data: buf[..<end.lowerBound], encoding: .utf8) else { return .reject(400, "bad header encoding") }

        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[2] == "HTTP/1.1" || start[2] == "HTTP/1.0", !start[0].isEmpty, start[1].hasPrefix("/") else {
            return .reject(400, "bad request line")
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return .reject(400, "bad header") }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.contains(" ") else { return .reject(400, "bad header name") }
            // Duplicates of these would let two layers disagree about the request (smuggling, auth confusion).
            if headers[name] != nil, ["content-length", "host", "authorization", "origin", "mcp-session-id", "transfer-encoding"].contains(name) {
                return .reject(400, "duplicate \(name)")
            }
            headers[name] = value
        }
        let method = String(start[0])
        if headers["expect"] != nil { return .reject(417, "Expect is not supported") }
        if headers["transfer-encoding"] != nil { return .reject(411, "chunked bodies are not supported; send Content-Length") }

        var length = 0
        if let cl = headers["content-length"] {
            guard !cl.isEmpty, cl.count <= 9, cl.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(cl) else {
                return .reject(400, "bad Content-Length")
            }
            length = n
        } else if method == "POST" {
            return .reject(411, "Content-Length required")
        }
        guard length <= maxBodyBytes else { return .reject(413, "body over 1 MB") }

        let bodyStart = end.upperBound
        guard buf.count - bodyStart >= length else { return .incomplete }
        let body = buf.subdata(in: bodyStart..<(bodyStart + length))
        return .request(HTTPRequest(method: method, target: String(start[1]), headers: headers, body: body),
                        consumed: bodyStart + length)
    }
}

public struct HTTPGuard: Sendable {
    public let port: Int
    public let token: String

    public init(port: Int, token: String) {
        self.port = port
        self.token = token
    }

    /// Returns a rejection, or nil when the request may reach the MCP layer.
    public func check(_ r: HTTPRequest) -> HTTPResponse? {
        guard r.path == "/mcp" else { return .text(404, "not found") }
        let host = (r.header("host") ?? "").lowercased()
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else { return .text(403, "bad Host") }
        // Browsers always send Origin; agents don't. Any Origin (even "null") is refused.
        guard r.header("origin") == nil else { return .text(403, "Origin not allowed") }
        guard let auth = r.header("authorization"), auth.hasPrefix("Bearer "),
              HTTPGuard.constantTimeEqual(String(auth.dropFirst(7)), token) else {
            return .text(401, "missing or wrong token", headers: [("WWW-Authenticate", "Bearer")])
        }
        guard r.method == "POST" || r.method == "DELETE" else {
            return .text(405, "use POST (GET/SSE is not supported)", headers: [("Allow", "POST, DELETE")])
        }
        return nil
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = UInt8(x.count == y.count ? 0 : 1)
        for i in 0..<max(x.count, y.count) {
            diff |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
        }
        return diff == 0
    }
}
