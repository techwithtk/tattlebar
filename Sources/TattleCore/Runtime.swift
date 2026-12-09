import Foundation

/// Talks to a running proxy's control API over loopback.
public struct ControlClient: Sendable {
    public let port: UInt16
    public let token: String

    public init(port: UInt16, token: String) {
        self.port = port
        self.token = token
    }

    public init(runtime: RuntimeInfo) {
        self.init(port: runtime.port, token: runtime.token)
    }

    public struct Response: Sendable {
        public var status: Int
        public var body: Data
        public var text: String { String(data: body, encoding: .utf8) ?? "" }
    }

    /// A blocking request to `/__tattle/<route>`. Returns nil if the proxy cannot be reached.
    public func request(_ route: String, query: [String: String] = [:], method: String = "GET", timeout: TimeInterval = 4) -> Response? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = ControlAPI.prefix + route
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(token, forHTTPHeaderField: ControlAPI.tokenHeader)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]  // never route control calls through any proxy
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        let done = DispatchSemaphore(value: 0)
        let box = ResponseBox()
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                box.value = Response(status: http.statusCode, body: data ?? Data())
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return box.value
    }

    public func ping() -> PingDTO? {
        guard let response = request("ping", timeout: 1.5), response.status == 200 else { return nil }
        return try? ControlAPI.decoder().decode(PingDTO.self, from: response.body)
    }

    public func summary(query: [String: String] = [:]) -> SummaryDTO? {
        guard let response = request("summary", query: query), response.status == 200 else { return nil }
        return try? ControlAPI.decoder().decode(SummaryDTO.self, from: response.body)
    }

    private final class ResponseBox: @unchecked Sendable {
        var value: Response?
    }
}

/// Store, rules, known hosts, proxy and control API, wired together.
/// The menu-bar app and `tattle serve` both run exactly this.
public final class ProxyRuntime: @unchecked Sendable {
    public let storage: Storage
    public let store: TrafficStore
    public let rules: BlockRules
    public let knownHosts: KnownHosts
    public let server: ProxyServer
    public private(set) var info: RuntimeInfo?
    private let listenerLock = NSLock()
    private var sessionListeners: [SessionListener] = []

    public init(directory: URL = Storage.defaultDirectory()) throws {
        storage = try Storage(directory: directory)
        store = TrafficStore(storage: storage)
        rules = BlockRules(storage: storage)
        knownHosts = KnownHosts.loadDefault(appSupport: directory)
        server = ProxyServer(store: store, rules: rules)
    }

    /// The proxy already running from this folder, if it answers.
    public static func running(in directory: URL = Storage.defaultDirectory()) -> RuntimeInfo? {
        guard let storage = try? Storage(directory: directory), let info = storage.readRuntime() else { return nil }
        guard let ping = ControlClient(runtime: info).ping(), ping.app == Tattle.appName else { return nil }
        return info
    }

    /// Loads history, starts listening on loopback and writes `runtime.json`.
    @discardableResult
    public func start(preferredPort: UInt16 = Tattle.preferredPort) throws -> RuntimeInfo {
        store.loadPersisted()
        let token = Storage.makeToken()
        let api = ControlAPI(
            store: store,
            rules: rules,
            knownHosts: knownHosts,
            token: token,
            allocateListener: { [weak self] in self?.openSessionListener($0) },
            closeListener: { [weak self] in self?.closeSessionListener(port: $0) ?? false }
        )
        server.controlHandler = { head, port in api.handle(head, listenerPort: port) }

        let port: UInt16
        do {
            port = try server.start(port: preferredPort)
        } catch {
            // The preferred port is taken. Any free port will do; `tattle` reads the real one from runtime.json.
            port = try server.start(port: 0)
        }
        let runtime = RuntimeInfo(
            port: port,
            token: token,
            pid: ProcessInfo.processInfo.processIdentifier,
            version: Tattle.version,
            startedAt: Date()
        )
        try storage.writeRuntime(runtime)
        info = runtime
        restoreSessionListeners()
        return runtime
    }

    // MARK: Per-session ports

    /// Opens a loopback port for one launch of an agent. Every connection to it is attributed to
    /// that launch, whatever the client sends. This is how `tattle run` labels traffic by default.
    public func openSessionListener(_ identity: ListenerIdentity) -> UInt16? {
        guard let port = try? server.start(port: 0, identity: identity) else { return nil }
        listenerLock.lock()
        sessionListeners.append(SessionListener(port: port, label: identity.label, session: identity.session, created: Date()))
        let snapshot = sessionListeners
        listenerLock.unlock()
        storage.saveListeners(snapshot)
        return port
    }

    /// Closes a per-session port. The main port cannot be closed this way.
    @discardableResult
    public func closeSessionListener(port: UInt16) -> Bool {
        listenerLock.lock()
        let known = sessionListeners.contains { $0.port == port }
        sessionListeners.removeAll { $0.port == port }
        let snapshot = sessionListeners
        listenerLock.unlock()
        guard known else { return false }
        storage.saveListeners(snapshot)
        return server.stopListener(port: port)
    }

    public var sessionPorts: [SessionListener] {
        listenerLock.lock()
        defer { listenerLock.unlock() }
        return sessionListeners
    }

    /// After a restart, agents that are still running keep pointing at their old port.
    /// Open those ports again so they recover. Entries older than a day are dropped.
    private func restoreSessionListeners() {
        let cutoff = Date().addingTimeInterval(-86_400)
        var restored: [SessionListener] = []
        for entry in storage.loadListeners() where entry.created > cutoff {
            let identity = ListenerIdentity(label: entry.label, session: entry.session)
            if (try? server.start(port: entry.port, identity: identity)) != nil {
                restored.append(entry)
            }
        }
        listenerLock.lock()
        sessionListeners = restored
        listenerLock.unlock()
        storage.saveListeners(restored)
    }

    /// Blocks a host and closes tunnels already open to it.
    public func block(_ host: String) {
        rules.block(host)
        server.dropConnections { [rules] in rules.isBlocked($0) }
    }

    public func unblock(_ host: String) {
        rules.unblock(host)
    }

    public func stop() {
        server.stop()
        store.closeAllOpen()
        if let info, storage.readRuntime()?.pid == info.pid {
            storage.clearRuntime()
        }
        info = nil
    }
}
