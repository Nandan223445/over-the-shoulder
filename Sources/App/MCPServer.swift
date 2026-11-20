// Loopback MCP server on 127.0.0.1:47823 (fixed port, EO3). Everything runs on the main queue;
// one request at a time per connection. A second request arriving while one is in flight
// (pipelining) or the connection closing mid-call cancels that call (EO4: a step-only cancel).
import Core
import Foundation
import Network

/// Lets a long-running tool notice that the client gave up.
final class CallToken {
    let key: String
    weak var connection: Connection?
    private(set) var cancelReason: String?
    init(key: String) { self.key = key }
    var isCancelled: Bool { cancelReason != nil }
    func cancel(_ reason: String) { if cancelReason == nil { cancelReason = reason } }
}

@MainActor
final class MCPServer {
    nonisolated static let defaultPort = 47823

    let port: Int
    private(set) var guard_: HTTPGuard
    let mcp: MCPCore
    let tools: Tools
    private var listener: NWListener?
    private var inflight: [String: CallToken] = [:]
    private(set) var state = "starting"
    var onStateChange: (() -> Void)?

    init(port: Int = MCPServer.defaultPort, token: String, tools: Tools, includeSpike: Bool, includeDemo: Bool = false) {
        self.port = port
        self.guard_ = HTTPGuard(port: port, token: token)
        self.mcp = MCPCore(tools: ToolCatalog.definitions(includeSpike: includeSpike, includeDemo: includeDemo),
                           name: OTS.name, version: OTS.version, instructions: ToolCatalog.instructions)
        self.tools = tools
    }

    /// After a token change, every new request needs the new token (connected agents get 401 until re-setup).
    func setToken(_ token: String) { guard_ = HTTPGuard(port: port, token: token) }

    func start() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!)
        do {
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] c in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    Connection(c, server: self).start()
                }
            }
            l.stateUpdateHandler = { [weak self] s in
                MainActor.assumeIsolated { self?.listenerState(s) }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            state = "failed"
            RunLog.event("server_failed", ["error": "\(error)"])
        }
    }

    private func listenerState(_ s: NWListener.State) {
        switch s {
        case .ready: state = "listening"
        case .failed(let e): state = "port \(port) busy"; RunLog.event("server_failed", ["error": "\(e)"])
        default: return
        }
        RunLog.event("server_state", ["state": state])
        onStateChange?()
    }

    func handle(_ req: HTTPRequest, on conn: Connection) {
        if let reject = guard_.check(req) {
            RunLog.event("http_reject", ["status": reject.status, "method": req.method])
            conn.send(reject, close: true)
            return
        }
        switch mcp.handle(req) {
        case .respond(let r):
            conn.send(r, close: false)
        case .sessionEnded(let sid, let r):
            RunLog.event("mcp_session_deleted", [:])
            tools.mcpSessionEnded(sid)
            conn.send(r, close: false)
        case .cancelled(let rid, let sid, let r):
            if let t = inflight["\(sid)#\(rid)"] {
                t.cancel("notifications/cancelled")
                t.connection?.closeNow()  // its response is dropped; don't leave that connection waiting
            }
            RunLog.event("call_cancelled", ["via": "notifications/cancelled", "id": rid.description])
            conn.send(r, close: false)
        case .callTool(let id, let name, let args, let sid):
            let token = CallToken(key: "\(sid)#\(id)")
            token.connection = conn
            inflight[token.key] = token
            conn.current = token
            Task { @MainActor in
                let (payload, isError, jpeg) = await self.tools.call(name, args, session: sid, token: token)
                self.inflight[token.key] = nil
                conn.current = nil
                if token.isCancelled {
                    RunLog.event("result_dropped", ["tool": name, "reason": token.cancelReason ?? ""])
                    return
                }
                conn.send(MCPCore.toolResult(id, payload, isError: isError, jpeg: jpeg), close: false)
            }
        }
    }
}

@MainActor
final class Connection {
    let c: NWConnection
    unowned let server: MCPServer
    private var buffer = Data()
    private var busy = false
    private var closed = false
    var current: CallToken?

    init(_ c: NWConnection, server: MCPServer) {
        self.c = c
        self.server = server
    }

    func start() {
        c.stateUpdateHandler = { [self] s in
            MainActor.assumeIsolated {
                switch s {
                case .failed, .cancelled: markClosed("connection_closed")
                default: break
                }
            }
        }
        c.start(queue: .main)
        receive()
    }

    private func receive() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, done, error in
            MainActor.assumeIsolated { received(data, done: done, error: error) }
        }
    }

    private func received(_ data: Data?, done: Bool, error: NWError?) {
        if let data, !data.isEmpty {
            if busy {  // pipelined while a call is in flight: close (EO8), which cancels the call
                RunLog.event("pipelined_close", [:])
                c.cancel()
                return
            }
            buffer.append(data)
            process()
        }
        if done || error != nil {
            markClosed("connection_closed")
            c.cancel()
            return
        }
        receive()
    }

    private func process() {
        guard !busy, !closed else { return }
        switch HTTPParser.parse(buffer) {
        case .incomplete:
            // A request that never finishes arriving is dropped after 10 s (no slow-loris on loopback).
            let size = buffer.count
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.closed, !self.busy, !self.buffer.isEmpty, self.buffer.count == size else { return }
                    self.closeNow()
                }
            }
            return
        case .reject(let status, let why):
            RunLog.event("http_reject", ["status": status])
            busy = true  // no more parsing on this connection; it closes after the reply
            buffer.removeAll()
            send(.text(status, why), close: true)
        case .request(let req, let consumed):
            buffer.removeFirst(consumed)
            busy = true
            server.handle(req, on: self)
        }
    }

    func closeNow() {
        markClosed("connection_closed")
        c.cancel()
    }

    func send(_ r: HTTPResponse, close: Bool) {
        guard !closed else { return }
        let closeAfter = close || !buffer.isEmpty  // bytes beyond one request = pipelining → finish, then close
        c.send(content: r.serialize(keepAlive: !closeAfter), completion: .contentProcessed { [self] _ in
            MainActor.assumeIsolated {
                if closeAfter {
                    c.cancel()
                } else {
                    busy = false
                    process()
                }
            }
        })
    }

    private func markClosed(_ reason: String) {
        guard !closed else { return }
        closed = true
        if let t = current {
            t.cancel(reason)
            RunLog.event("call_cancelled", ["via": reason])
        }
    }
}
