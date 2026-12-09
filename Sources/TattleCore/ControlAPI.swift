import Foundation

public struct ControlResponse: Sendable {
    public var status: Int
    public var contentType: String
    public var body: Data

    public init(status: Int, contentType: String = "application/json", body: Data) {
        self.status = status
        self.contentType = contentType
        self.body = body
    }

    public static func text(_ status: Int, _ message: String) -> ControlResponse {
        ControlResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data((message + "\n").utf8))
    }
}

// What the control API returns. Public so `tattle` can decode it.

public struct PingDTO: Codable, Sendable {
    public var app: String
    public var version: String
    public var port: UInt16
}

public struct HostDTO: Codable, Sendable {
    public var host: String
    public var ports: [Int]
    public var bytesUp: Int
    public var bytesDown: Int
    public var connections: Int
    public var blockedAttempts: Int
    public var failed: Int
    public var active: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var owner: String?
    public var category: String?
    public var telemetry: Bool
    public var blocked: Bool
}

public struct AgentDTO: Codable, Sendable {
    public var agent: String
    public var displayName: String
    public var session: String?
    public var sessions: Int
    public var bytesUp: Int
    public var bytesDown: Int
    public var connections: Int
    public var blockedAttempts: Int
    public var failed: Int
    public var active: Int
    public var telemetryHosts: Int
    public var start: Date
    public var lastSeen: Date
    public var hosts: [HostDTO]
}

public struct SummaryDTO: Codable, Sendable {
    public var version: String
    public var generatedAt: Date
    public var blocked: [String]
    public var agents: [AgentDTO]
}

public struct ListenerDTO: Codable, Sendable {
    public var port: UInt16
    public var label: String
}

/// A small HTTP API on the proxy port, for `tattle` and for tests.
/// It answers only requests addressed to the proxy itself (`GET /__tattle/...`),
/// only when the Host header is a loopback name, and (except `ping`) only with the token
/// from `runtime.json`, which is readable by the current user alone.
public final class ControlAPI: @unchecked Sendable {
    public static let prefix = "/__tattle/"
    public static let tokenHeader = "X-Tattle-Token"

    private let store: TrafficStore
    private let rules: BlockRules
    private let knownHosts: KnownHosts
    private let token: String
    private let allocateListener: (ListenerIdentity) -> UInt16?
    private let closeListener: (UInt16) -> Bool

    public init(
        store: TrafficStore,
        rules: BlockRules,
        knownHosts: KnownHosts,
        token: String,
        allocateListener: @escaping (ListenerIdentity) -> UInt16? = { _ in nil },
        closeListener: @escaping (UInt16) -> Bool = { _ in false }
    ) {
        self.store = store
        self.rules = rules
        self.knownHosts = knownHosts
        self.token = token
        self.allocateListener = allocateListener
        self.closeListener = closeListener
    }

    public func handle(_ head: HTTPRequestHead, listenerPort: UInt16) -> ControlResponse {
        guard ControlAPI.isLoopbackHostHeader(head.value(for: "Host")) else {
            return .text(403, "TattleBar: control requests must use a loopback Host header")
        }
        guard let components = URLComponents(string: "http://local" + head.target) else {
            return .text(400, "TattleBar: bad request target")
        }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        let path = components.path

        if path == ControlAPI.prefix + "ping" {
            return json(PingDTO(app: Tattle.appName, version: Tattle.version, port: listenerPort))
        }
        guard path.hasPrefix(ControlAPI.prefix) else {
            return .text(404, "TattleBar proxy. This port speaks HTTP proxy, not web.")
        }
        guard let given = head.value(for: ControlAPI.tokenHeader), given == token else {
            return .text(401, "TattleBar: missing or wrong \(ControlAPI.tokenHeader)")
        }

        let route = String(path.dropFirst(ControlAPI.prefix.count))
        switch (head.method, route) {
        case ("GET", "summary"):
            return json(summary(query: query))
        case ("GET", "records"):
            return json(store.records())
        case ("GET", "receipt.md"):
            guard let receipt = receipt(query: query) else {
                return .text(404, "TattleBar: nothing recorded for that agent or session")
            }
            return ControlResponse(
                status: 200,
                contentType: "text/markdown; charset=utf-8",
                body: Data(receipt.markdown().utf8)
            )
        case ("GET", "blocked"):
            return json(rules.hosts)
        case ("POST", "block"):
            guard let host = query["host"], !HostPattern.normalize(host).isEmpty else {
                return .text(400, "TattleBar: host is required")
            }
            rules.block(host)
            return json(rules.hosts)
        case ("POST", "unblock"):
            guard let host = query["host"], !HostPattern.normalize(host).isEmpty else {
                return .text(400, "TattleBar: host is required")
            }
            rules.unblock(host)
            return json(rules.hosts)
        case ("POST", "listener"):
            guard let raw = query["label"], let label = AttributionParser.sanitize(raw) else {
                return .text(400, "TattleBar: label is required")
            }
            let identity = ListenerIdentity(label: label, session: query["session"].flatMap(AttributionParser.sanitize))
            guard let port = allocateListener(identity) else {
                return .text(500, "TattleBar: could not open a listener")
            }
            return json(ListenerDTO(port: port, label: label))
        case ("POST", "listener/close"):
            guard let port = query["port"].flatMap({ UInt16($0) }) else {
                return .text(400, "TattleBar: port is required")
            }
            return closeListener(port) ? .text(200, "closed") : .text(404, "TattleBar: no session listener on that port")
        default:
            return .text(404, "TattleBar: no such control route")
        }
    }

    // MARK: Building answers

    public func summary(query: [String: String] = [:]) -> SummaryDTO {
        let records = store.records()
        var agents: [AgentSummary]
        if let session = query["session"], !session.isEmpty {
            agents = Summarizer.session(session, from: records).map { [$0] } ?? []
        } else {
            let scope = SummaryScope(rawValue: query["scope"] ?? "latest") ?? .latest
            agents = Summarizer.agents(from: records, scope: scope)
        }
        if let agent = query["agent"], !agent.isEmpty {
            agents = agents.filter { $0.agent == agent }
        }
        return SummaryDTO(
            version: Tattle.version,
            generatedAt: Date(),
            blocked: rules.hosts,
            agents: agents.map(dto)
        )
    }

    public func receipt(query: [String: String]) -> Receipt? {
        let records = store.records()
        var summary: AgentSummary?
        if let session = query["session"], !session.isEmpty {
            summary = Summarizer.session(session, from: records)
        } else {
            let scope = SummaryScope(rawValue: query["scope"] ?? "latest") ?? .latest
            let agents = Summarizer.agents(from: records, scope: scope)
            if let agent = query["agent"], !agent.isEmpty {
                summary = agents.first { $0.agent == agent }
            } else {
                summary = agents.first
            }
        }
        return summary.map { Receipt(summary: $0, knownHosts: knownHosts) }
    }

    private func dto(_ agent: AgentSummary) -> AgentDTO {
        let hosts = agent.hosts.map { host -> HostDTO in
            let known = knownHosts.lookup(host.host)
            return HostDTO(
                host: host.host,
                ports: host.ports,
                bytesUp: host.bytesUp,
                bytesDown: host.bytesDown,
                connections: host.connections,
                blockedAttempts: host.blockedAttempts,
                failed: host.failed,
                active: host.active,
                firstSeen: host.firstSeen,
                lastSeen: host.lastSeen,
                owner: known?.name,
                category: known?.category,
                telemetry: known?.isTelemetry ?? false,
                blocked: rules.isBlocked(host.host)
            )
        }
        return AgentDTO(
            agent: agent.agent,
            displayName: AgentNames.display(for: agent.agent),
            session: agent.session,
            sessions: agent.sessions,
            bytesUp: agent.bytesUp,
            bytesDown: agent.bytesDown,
            connections: agent.connections,
            blockedAttempts: agent.blockedAttempts,
            failed: agent.failed,
            active: agent.active,
            telemetryHosts: hosts.filter(\.telemetry).count,
            start: agent.start,
            lastSeen: agent.lastSeen,
            hosts: hosts
        )
    }

    private func json<T: Encodable>(_ value: T) -> ControlResponse {
        let encoder = Storage.makeEncoder()
        encoder.outputFormatting.insert(.prettyPrinted)
        guard let data = try? encoder.encode(value) else {
            return .text(500, "TattleBar: could not encode the answer")
        }
        return ControlResponse(status: 200, body: data)
    }

    /// Guards against DNS rebinding: a web page cannot make its own domain count as loopback here.
    public static func isLoopbackHostHeader(_ value: String?) -> Bool {
        guard let value, let parsed = try? HTTPHeadParser.parseAuthority(value, defaultPort: 80) else {
            return false
        }
        return ["127.0.0.1", "localhost", "::1"].contains(parsed.host)
    }

    public static func decoder() -> JSONDecoder {
        Storage.makeDecoder()
    }
}
