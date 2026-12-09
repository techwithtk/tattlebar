import Foundation

/// Bytes moved in one whole second of a connection's life.
/// Stored as `[t, up, down]` to keep the log small.
public struct ByteSample: Codable, Equatable, Sendable {
    /// Whole seconds since the connection started.
    public var t: Int
    public var up: Int
    public var down: Int

    public init(t: Int, up: Int, down: Int) {
        self.t = t
        self.up = up
        self.down = down
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        t = try container.decode(Int.self)
        up = try container.decode(Int.self)
        down = try container.decode(Int.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(t)
        try container.encode(up)
        try container.encode(down)
    }
}

public enum ConnectionKind: String, Codable, Sendable {
    /// A `CONNECT` tunnel. Almost always TLS. The proxy sees only encrypted bytes.
    case connect
    /// A plain-HTTP request forwarded by the proxy.
    case http
}

public enum ConnectionOutcome: String, Codable, Sendable {
    case open
    case closed
    /// Refused by a block rule. No connection to the host was made.
    case blocked
    /// The host could not be reached.
    case failed
}

/// One connection an agent made through the proxy.
/// This is everything TattleBar knows: where, how much, when. Never what.
public struct ConnectionRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var agent: String
    public var session: String?
    public var host: String
    public var port: Int
    public var kind: ConnectionKind
    public var start: Date
    public var end: Date?
    /// Bytes the agent sent to the host.
    public var bytesUp: Int
    /// Bytes the host sent back.
    public var bytesDown: Int
    public var outcome: ConnectionOutcome
    public var samples: [ByteSample]
    public var note: String?

    public init(
        id: UUID = UUID(),
        agent: String,
        session: String? = nil,
        host: String,
        port: Int,
        kind: ConnectionKind = .connect,
        start: Date,
        end: Date? = nil,
        bytesUp: Int = 0,
        bytesDown: Int = 0,
        outcome: ConnectionOutcome = .open,
        samples: [ByteSample] = [],
        note: String? = nil
    ) {
        self.id = id
        self.agent = agent
        self.session = session
        self.host = host
        self.port = port
        self.kind = kind
        self.start = start
        self.end = end
        self.bytesUp = bytesUp
        self.bytesDown = bytesDown
        self.outcome = outcome
        self.samples = samples
        self.note = note
    }

    public var isActive: Bool { outcome == .open }

    /// The last moment anything happened on this connection.
    public var lastActivity: Date {
        if let end { return end }
        if let last = samples.last { return start.addingTimeInterval(Double(last.t) + 1) }
        return start
    }

    /// Adds bytes at `date`, merging into the current one-second sample.
    public mutating func add(up: Int, down: Int, at date: Date) {
        guard up > 0 || down > 0 else { return }
        bytesUp += up
        bytesDown += down
        let t = max(0, Int(date.timeIntervalSince(start)))
        if let last = samples.indices.last, samples[last].t == t {
            samples[last].up += up
            samples[last].down += down
        } else {
            samples.append(ByteSample(t: t, up: up, down: down))
        }
    }

    /// The record as it stood at `date`. Nil if the connection had not started yet.
    /// Used to replay a recorded session frame by frame.
    public func state(at date: Date) -> ConnectionRecord? {
        guard start <= date else { return nil }
        if let end, end <= date { return self }
        var copy = self
        let limit = Int(date.timeIntervalSince(start))
        copy.samples = samples.filter { $0.t <= limit }
        copy.bytesUp = copy.samples.reduce(0) { $0 + $1.up }
        copy.bytesDown = copy.samples.reduce(0) { $0 + $1.down }
        if outcome == .blocked || outcome == .failed {
            // These are decided the instant they start.
            return copy
        }
        copy.end = nil
        copy.outcome = .open
        return copy
    }
}

/// Written to the app-support folder while the proxy runs, so `tattle` can find it.
public struct RuntimeInfo: Codable, Equatable, Sendable {
    public var port: UInt16
    /// Required for every control request except `ping`. Stops other local pages poking the API.
    public var token: String
    public var pid: Int32
    public var version: String
    public var startedAt: Date

    public init(port: UInt16, token: String, pid: Int32, version: String, startedAt: Date) {
        self.port = port
        self.token = token
        self.pid = pid
        self.version = version
        self.startedAt = startedAt
    }
}

/// A port opened for one `tattle run`. Everything that connects to it belongs to that launch.
public struct SessionListener: Codable, Equatable, Sendable {
    public var port: UInt16
    public var label: String
    public var session: String?
    public var created: Date

    public init(port: UInt16, label: String, session: String?, created: Date) {
        self.port = port
        self.label = label
        self.session = session
        self.created = created
    }
}

public enum Tattle {
    public static let version = "0.1.0"
    public static let appName = "TattleBar"
    /// Tried first so exported variables keep working across restarts. Falls back to any free port.
    public static let preferredPort: UInt16 = 47_113
}
