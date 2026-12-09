import Foundation

/// A session, ready to share. Built only from recorded connections: no estimates, no extras.
public struct Receipt: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String { host }
        public var host: String
        /// Who runs the host, when the known-hosts list says so.
        public var owner: String?
        public var badge: String?
        public var isTelemetry: Bool
        public var bytesUp: Int
        public var bytesDown: Int
        public var connections: Int
        public var blockedAttempts: Int
        public var failed: Int
    }

    public var agent: String
    public var displayName: String
    public var session: String?
    public var sessions: Int
    public var start: Date
    public var end: Date
    public var lines: [Line]
    public var bytesUp: Int
    public var bytesDown: Int
    public var connections: Int
    public var blockedAttempts: Int
    public var telemetryHosts: Int
    public var timeline: [Int]

    public init(summary: AgentSummary, knownHosts: KnownHosts) {
        agent = summary.agent
        displayName = AgentNames.display(for: summary.agent)
        session = summary.session
        sessions = summary.sessions
        start = summary.start
        end = summary.lastSeen
        lines = summary.hosts.map { host in
            let known = knownHosts.lookup(host.host)
            return Line(
                host: host.host,
                owner: known?.name,
                badge: known?.badge,
                isTelemetry: known?.isTelemetry ?? false,
                bytesUp: host.bytesUp,
                bytesDown: host.bytesDown,
                connections: host.connections,
                blockedAttempts: host.blockedAttempts,
                failed: host.failed
            )
        }
        bytesUp = summary.bytesUp
        bytesDown = summary.bytesDown
        connections = summary.connections
        blockedAttempts = summary.blockedAttempts
        telemetryHosts = lines.filter(\.isTelemetry).count
        timeline = summary.timeline
    }

    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// "Claude Code, 20 min: 6 hosts, 4.2 MB sent"
    public var headline: String {
        "\(displayName), \(Format.duration(duration)): \(Format.count(lines.count, "host")), \(Format.bytes(bytesUp)) sent"
    }

    public func markdown(timeZone: TimeZone = .current) -> String {
        var out: [String] = []
        out.append("# TattleBar session receipt")
        out.append("")
        out.append("**\(headline)**")
        out.append("")
        out.append("| | |")
        out.append("|---|---|")
        out.append("| Agent | \(displayName) (`\(agent)`) |")
        if let session {
            out.append("| Session | `\(session)` |")
        } else if sessions > 1 {
            out.append("| Sessions | \(sessions) |")
        }
        out.append("| Started | \(Format.dateTime(start, timeZone: timeZone)) |")
        out.append("| Duration | \(Format.duration(duration)) |")
        out.append("| Hosts | \(lines.count) |")
        out.append("| Connections | \(connections) |")
        out.append("| Sent | \(Format.bytes(bytesUp)) |")
        out.append("| Received | \(Format.bytes(bytesDown)) |")
        out.append("| Telemetry / analytics hosts | \(telemetryHosts) |")
        if blockedAttempts > 0 {
            out.append("| Connections you blocked | \(blockedAttempts) |")
        }
        out.append("")
        out.append("| Host | What it is | Sent | Received | Connections |")
        out.append("|---|---|---:|---:|---:|")
        for line in lines {
            var what = [line.owner, line.badge?.lowercased()].compactMap { $0 }.joined(separator: ", ")
            if what.isEmpty { what = "not in the known-hosts list" }
            if line.blockedAttempts > 0 { what += " (blocked \(line.blockedAttempts)x)" }
            out.append(
                "| `\(line.host)` | \(what) | \(Format.bytes(line.bytesUp)) | \(Format.bytes(line.bytesDown)) | \(line.connections) |"
            )
        }
        out.append("")
        out.append(
            "_Recorded by TattleBar \(Tattle.version), a local proxy. It sees host names and byte counts of traffic that "
            + "honours the proxy variables. It never decrypts TLS and never sees content. Byte counts are encrypted "
            + "bytes on the wire._"
        )
        out.append("")
        return out.joined(separator: "\n")
    }
}
