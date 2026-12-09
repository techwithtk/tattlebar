import Foundation
import Network

public enum ProxyError: Error, CustomStringConvertible {
    case listenFailed(String)
    case timedOut

    public var description: String {
        switch self {
        case .listenFailed(let why): return "could not listen: \(why)"
        case .timedOut: return "listener did not become ready"
        }
    }
}

/// A local HTTP proxy that counts, and never looks inside.
///
/// - Listens on 127.0.0.1 only.
/// - `CONNECT host:port` becomes an opaque byte tunnel. TLS is never terminated:
///   there is no certificate, no root, no decryption.
/// - Plain `http://` requests are forwarded one per connection.
/// - Requests addressed to the proxy itself go to the control handler.
public final class ProxyServer: @unchecked Sendable {
    public typealias ControlHandler = (HTTPRequestHead, UInt16) -> ControlResponse

    public let store: TrafficStore
    public let rules: BlockRules

    /// Answers `GET /__tattle/...`. Runs off the proxy queue, so it may block.
    public var controlHandler: ControlHandler?

    fileprivate let queue = DispatchQueue(label: "dev.tattlebar.proxy")
    private let lock = NSLock()
    private var listeners: [UInt16: NWListener] = [:]
    private var identities: [UInt16: ListenerIdentity] = [:]
    private var connections: [ObjectIdentifier: ProxyConnection] = [:]

    public init(store: TrafficStore, rules: BlockRules) {
        self.store = store
        self.rules = rules
    }

    /// Ports currently listening.
    public var ports: [UInt16] {
        lock.lock()
        defer { lock.unlock() }
        return listeners.keys.sorted()
    }

    /// Starts a listener on 127.0.0.1. Port 0 means "any free port".
    /// With an identity, every connection on this port is attributed to that agent.
    /// Blocks until the listener is ready. Do not call from the proxy queue.
    @discardableResult
    public func start(port: UInt16 = 0, identity: ListenerIdentity? = nil) throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.acceptLocalOnly = true
        // Loopback only. This is the whole network exposure of the app.
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port) ?? .any
        )
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw ProxyError.listenFailed("\(error)")
        }

        let ready = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var result: Result<UInt16, ProxyError>?
        func settle(_ value: Result<UInt16, ProxyError>) {
            resultLock.lock()
            let first = result == nil
            if first { result = value }
            resultLock.unlock()
            if first { ready.signal() }
        }

        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if let bound = listener.port?.rawValue {
                    settle(.success(bound))
                } else {
                    settle(.failure(.listenFailed("no port")))
                }
            case .failed(let error):
                settle(.failure(.listenFailed("\(error)")))
            case .waiting(let error):
                settle(.failure(.listenFailed("\(error)")))
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            guard let self, let bound = listener?.port?.rawValue else {
                connection.cancel()
                return
            }
            self.accept(connection, listenerPort: bound)
        }
        listener.start(queue: queue)

        guard ready.wait(timeout: .now() + 5) == .success else {
            listener.cancel()
            throw ProxyError.timedOut
        }
        resultLock.lock()
        let settled = result
        resultLock.unlock()
        switch settled {
        case .success(let bound):
            lock.lock()
            listeners[bound] = listener
            if let identity { identities[bound] = identity }
            lock.unlock()
            return bound
        case .failure(let error):
            listener.cancel()
            throw error
        case .none:
            listener.cancel()
            throw ProxyError.timedOut
        }
    }

    /// Stops one listener. Tunnels already open through it keep running.
    @discardableResult
    public func stopListener(port: UInt16) -> Bool {
        lock.lock()
        let listener = listeners.removeValue(forKey: port)
        identities[port] = nil
        lock.unlock()
        listener?.cancel()
        return listener != nil
    }

    /// Stops listening and closes every tunnel.
    public func stop() {
        lock.lock()
        let allListeners = Array(listeners.values)
        listeners = [:]
        identities = [:]
        lock.unlock()
        for listener in allListeners { listener.cancel() }
        queue.sync {
            for connection in Array(connections.values) { connection.finish(.closed, note: "proxy stopped") }
        }
    }

    /// Closes open tunnels to hosts that match. Called when a host is newly blocked,
    /// so the block takes effect at once instead of at the next connection.
    public func dropConnections(where shouldDrop: @escaping (String) -> Bool) {
        queue.async { [self] in
            for connection in Array(connections.values) {
                if let host = connection.host, shouldDrop(host) {
                    connection.finish(.closed, note: "host blocked")
                }
            }
        }
    }

    public var openConnectionCount: Int {
        queue.sync { connections.count }
    }

    private func accept(_ connection: NWConnection, listenerPort: UInt16) {
        lock.lock()
        let identity = identities[listenerPort]
        lock.unlock()
        let proxyConnection = ProxyConnection(
            server: self,
            client: connection,
            listenerPort: listenerPort,
            identity: identity
        )
        connections[ObjectIdentifier(proxyConnection)] = proxyConnection
        proxyConnection.start()
    }

    fileprivate func remove(_ connection: ProxyConnection) {
        connections[ObjectIdentifier(connection)] = nil
    }
}

/// One client connection and, once the target is known, its upstream connection.
/// Everything here runs on the server's serial queue.
private final class ProxyConnection {
    private weak var server: ProxyServer?
    private let queue: DispatchQueue
    private let client: NWConnection
    private let listenerPort: UInt16
    private let identity: ListenerIdentity?
    private var upstream: NWConnection?
    private var buffer = Data()
    private var recordID: UUID?
    private var finished = false
    private var clientDone = false
    private var upstreamDone = false
    private(set) var host: String?

    init(server: ProxyServer, client: NWConnection, listenerPort: UInt16, identity: ListenerIdentity?) {
        self.server = server
        self.queue = server.queue
        self.client = client
        self.listenerPort = listenerPort
        self.identity = identity
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.finish(.closed)
            default:
                break
            }
        }
        client.start(queue: queue)
        readHead()
    }

    // MARK: Reading the request head

    private func readHead() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let data, !data.isEmpty { self.buffer.append(data) }
            do {
                if let parsed = try HTTPHeadParser.parse(self.buffer) {
                    let rest = Data(self.buffer.dropFirst(parsed.consumed))
                    self.buffer = Data()
                    self.route(parsed.head, rest: rest)
                    return
                }
            } catch HTTPParseError.tooLarge {
                self.reply(status: 431, reason: "Request Header Fields Too Large", body: "TattleBar: request head too large")
                return
            } catch {
                self.reply(status: 400, reason: "Bad Request", body: "TattleBar: could not parse the request")
                return
            }
            if isComplete || error != nil {
                self.finish(.closed)
                return
            }
            self.readHead()
        }
    }

    private func route(_ head: HTTPRequestHead, rest: Data) {
        let target: ProxyTarget
        do {
            target = try HTTPHeadParser.target(of: head)
        } catch HTTPParseError.unsupported(let what) {
            reply(status: 501, reason: "Not Implemented", body: "TattleBar: \(what)")
            return
        } catch {
            reply(status: 400, reason: "Bad Request", body: "TattleBar: bad request target")
            return
        }
        let attribution = AttributionParser.resolve(
            proxyAuthorization: head.value(for: "Proxy-Authorization"),
            listener: identity
        )
        switch target {
        case .local:
            handleControl(head)
        case .connect(let host, let port):
            openUpstream(host: host, port: port, kind: .connect, attribution: attribution) { [weak self] in
                self?.tunnelEstablished(rest: rest)
            }
        case .http(let host, let port, let path):
            let request = ProxyConnection.originRequest(head: head, host: host, port: port, path: path, rest: rest)
            openUpstream(host: host, port: port, kind: .http, attribution: attribution) { [weak self] in
                self?.forward(first: request)
            }
        }
    }

    // MARK: Control API

    private func handleControl(_ head: HTTPRequestHead) {
        guard let handler = server?.controlHandler else {
            reply(status: 404, reason: "Not Found", body: "TattleBar proxy")
            return
        }
        let port = listenerPort
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let response = handler(head, port)
            self?.queue.async {
                self?.reply(
                    status: response.status,
                    reason: ProxyConnection.reason(for: response.status),
                    contentType: response.contentType,
                    bodyData: response.body
                )
            }
        }
    }

    // MARK: Upstream

    private func openUpstream(
        host: String,
        port: Int,
        kind: ConnectionKind,
        attribution: Attribution,
        onReady: @escaping () -> Void
    ) {
        guard let server else {
            finish(.closed)
            return
        }
        self.host = host
        if server.rules.isBlocked(host) {
            server.store.recordBlocked(attribution: attribution, host: host, port: port, kind: kind)
            reply(
                status: 403,
                reason: "Forbidden",
                extraHeaders: ["X-Tattle-Blocked: \(host)"],
                body: "Blocked by TattleBar: \(host). Unblock it in the menu bar or with `tattle unblock \(host)`."
            )
            return
        }
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            reply(status: 400, reason: "Bad Request", body: "TattleBar: bad port")
            return
        }
        recordID = server.store.open(attribution: attribution, host: host, port: port, kind: kind)

        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 20
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        upstream = connection
        var ready = false
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.finished else { return }
            switch state {
            case .ready:
                if !ready {
                    ready = true
                    onReady()
                }
            case .waiting(let error):
                // DNS failure, refused connection or no route all surface here before the first success.
                if !ready { self.upstreamFailed("\(error)") }
            case .failed(let error):
                if ready {
                    self.finish(.closed)
                } else {
                    self.upstreamFailed("\(error)")
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func upstreamFailed(_ why: String) {
        if let recordID {
            server?.store.close(id: recordID, outcome: .failed, note: why)
            self.recordID = nil
        }
        reply(status: 502, reason: "Bad Gateway", body: "TattleBar: could not reach \(host ?? "host"): \(why)")
    }

    private func tunnelEstablished(rest: Data) {
        guard let upstream else { return }
        let ok = Data("HTTP/1.1 200 Connection Established\r\nProxy-Agent: TattleBar/\(Tattle.version)\r\n\r\n".utf8)
        client.send(content: ok, completion: .contentProcessed { [weak self] error in
            guard let self, !self.finished else { return }
            if error != nil {
                self.finish(.closed)
                return
            }
            if rest.isEmpty {
                self.startPumps()
            } else {
                upstream.send(content: rest, completion: .contentProcessed { [weak self] error in
                    guard let self, !self.finished else { return }
                    if error != nil {
                        self.finish(.closed)
                        return
                    }
                    self.count(rest.count, up: true)
                    self.startPumps()
                })
            }
        })
    }

    private func forward(first request: Data) {
        guard let upstream else { return }
        upstream.send(content: request, completion: .contentProcessed { [weak self] error in
            guard let self, !self.finished else { return }
            if error != nil {
                self.finish(.closed)
                return
            }
            self.count(request.count, up: true)
            self.startPumps()
        })
    }

    private func startPumps() {
        guard let upstream else { return }
        pump(from: client, to: upstream, up: true)
        pump(from: upstream, to: client, up: false)
    }

    /// Copies bytes one way and counts them. The next read starts only after the write finished,
    /// so a slow reader slows the sender instead of filling memory.
    private func pump(from source: NWConnection, to destination: NWConnection, up: Bool) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    guard let self, !self.finished else { return }
                    if sendError != nil {
                        self.finish(.closed)
                        return
                    }
                    self.count(data.count, up: up)
                    if isComplete {
                        self.sourceEnded(up: up, destination: destination)
                    } else if error != nil {
                        self.finish(.closed)
                    } else {
                        self.pump(from: source, to: destination, up: up)
                    }
                })
            } else if isComplete {
                self.sourceEnded(up: up, destination: destination)
            } else if error != nil {
                self.finish(.closed)
            } else {
                self.pump(from: source, to: destination, up: up)
            }
        }
    }

    /// One side finished sending. Pass the end-of-stream on and wait for the other side.
    private func sourceEnded(up: Bool, destination: NWConnection) {
        if up { clientDone = true } else { upstreamDone = true }
        if clientDone && upstreamDone {
            finish(.closed)
            return
        }
        destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        // Do not wait for ever on a peer that never closes its half.
        queue.asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.finish(.closed)
        }
    }

    private func count(_ bytes: Int, up: Bool) {
        guard let recordID else { return }
        if up {
            server?.store.addBytes(id: recordID, up: bytes)
        } else {
            server?.store.addBytes(id: recordID, down: bytes)
        }
    }

    // MARK: Replies and teardown

    private func reply(
        status: Int,
        reason: String,
        extraHeaders: [String] = [],
        contentType: String = "text/plain; charset=utf-8",
        body: String = "",
        bodyData: Data? = nil
    ) {
        guard !finished else { return }
        let payload = bodyData ?? Data((body.isEmpty ? "" : body + "\n").utf8)
        var lines = ["HTTP/1.1 \(status) \(reason)"]
        lines.append("Content-Type: \(contentType)")
        lines.append("Content-Length: \(payload.count)")
        lines.append("Connection: close")
        lines.append(contentsOf: extraHeaders)
        var message = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        message.append(payload)
        client.send(content: message, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.finish(.closed)
        })
    }

    func finish(_ outcome: ConnectionOutcome, note: String? = nil) {
        guard !finished else { return }
        finished = true
        if let recordID {
            server?.store.close(id: recordID, outcome: outcome, note: note)
        }
        client.stateUpdateHandler = nil
        upstream?.stateUpdateHandler = nil
        client.cancel()
        upstream?.cancel()
        server?.remove(self)
    }

    // MARK: Helpers

    /// Rewrites a proxy-form request into what the origin server expects.
    /// Hop-by-hop proxy headers are dropped: the label in `Proxy-Authorization` never leaves this machine.
    static func originRequest(head: HTTPRequestHead, host: String, port: Int, path: String, rest: Data) -> Data {
        var lines = ["\(head.method) \(path) \(head.version)"]
        var hasHost = false
        for header in head.headers {
            let name = header.name.lowercased()
            if name == "proxy-authorization" || name == "proxy-connection" || name == "connection" { continue }
            if name == "host" { hasHost = true }
            lines.append("\(header.name): \(header.value)")
        }
        if !hasHost {
            lines.append(port == 80 ? "Host: \(host)" : "Host: \(host):\(port)")
        }
        // One request per connection keeps the accounting exact: one connection, one host.
        lines.append("Connection: close")
        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(rest)
        return data
    }

    static func reason(for status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 500: return "Internal Server Error"
        default: return "Status"
        }
    }
}

extension ProxyServer {
    /// Exposed for tests: the exact bytes sent to an origin for a plain-HTTP request.
    public static func originRequest(head: HTTPRequestHead, host: String, port: Int, path: String, rest: Data = Data()) -> Data {
        ProxyConnection.originRequest(head: head, host: host, port: port, path: path, rest: rest)
    }
}
