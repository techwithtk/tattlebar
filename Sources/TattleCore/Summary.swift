import Foundation

/// Everything one agent did with one host.
public struct HostSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { host }
    public var host: String
    public var ports: [Int]
    public var bytesUp: Int
    public var bytesDown: Int
    /// Connections that were allowed and reached the host.
    public var connections: Int
    /// Connections a block rule refused.
    public var blockedAttempts: Int
    /// Connections that could not reach the host.
    public var failed: Int
    /// Connections open right now.
    public var active: Int
    public var firstSeen: Date
    public var lastSeen: Date
    /// Bytes (both directions) per time bucket, over the agent's whole window.
    public var timeline: [Int]
}

/// Everything one agent did, grouped by host.
public struct AgentSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: String { agent + "|" + (session ?? "*") }
    public var agent: String
    /// Set when the summary covers exactly one launch of the agent.
    public var session: String?
    /// How many launches the summary covers.
    public var sessions: Int
    public var hosts: [HostSummary]
    public var bytesUp: Int
    public var bytesDown: Int
    public var connections: Int
    public var blockedAttempts: Int
    public var failed: Int
    public var active: Int
    public var start: Date
    public var lastSeen: Date
    public var timeline: [Int]

    public var duration: TimeInterval { max(0, lastSeen.timeIntervalSince(start)) }
}

public enum SummaryScope: String, Sendable {
    /// Each agent's most recent launch.
    case latest
    /// Everything recorded for each agent.
    case all
}

/// Pure functions from connection records to what the UI shows.
public enum Summarizer {
    public static let defaultBuckets = 32

    /// One summary per agent, most recently started first.
    public static func agents(
        from records: [ConnectionRecord],
        scope: SummaryScope,
        buckets: Int = defaultBuckets
    ) -> [AgentSummary] {
        let byAgent = Dictionary(grouping: records, by: \.agent)
        var result: [AgentSummary] = []
        for (agent, agentRecords) in byAgent {
            let chosen: [ConnectionRecord]
            switch scope {
            case .all:
                chosen = agentRecords
            case .latest:
                let bySession = Dictionary(grouping: agentRecords, by: { $0.session ?? "" })
                chosen = bySession.values.max { lhs, rhs in
                    latestStart(lhs) < latestStart(rhs)
                } ?? []
            }
            if let summary = summarize(agent: agent, records: chosen, buckets: buckets) {
                result.append(summary)
            }
        }
        return result.sorted {
            $0.start != $1.start ? $0.start > $1.start : $0.agent < $1.agent
        }
    }

    /// Summary of one session id, whichever agent it belongs to.
    public static func session(
        _ session: String,
        from records: [ConnectionRecord],
        buckets: Int = defaultBuckets
    ) -> AgentSummary? {
        let chosen = records.filter { $0.session == session }
        guard let agent = chosen.first?.agent else { return nil }
        return summarize(agent: agent, records: chosen.filter { $0.agent == agent }, buckets: buckets)
    }

    private static func latestStart(_ records: [ConnectionRecord]) -> Date {
        records.map(\.start).max() ?? .distantPast
    }

    /// Summarizes records that already belong to one agent.
    public static func summarize(
        agent: String,
        records: [ConnectionRecord],
        buckets: Int = defaultBuckets
    ) -> AgentSummary? {
        guard let start = records.map(\.start).min() else { return nil }
        let lastSeen = records.map(\.lastActivity).max() ?? start
        let sessionKeys = Set(records.map { $0.session ?? "" })
        let byHost = Dictionary(grouping: records, by: \.host)

        var hosts: [HostSummary] = []
        for (host, hostRecords) in byHost {
            let reached = hostRecords.filter { $0.outcome == .open || $0.outcome == .closed }
            hosts.append(HostSummary(
                host: host,
                ports: Array(Set(hostRecords.map(\.port))).sorted(),
                bytesUp: hostRecords.reduce(0) { $0 + $1.bytesUp },
                bytesDown: hostRecords.reduce(0) { $0 + $1.bytesDown },
                connections: reached.count,
                blockedAttempts: hostRecords.filter { $0.outcome == .blocked }.count,
                failed: hostRecords.filter { $0.outcome == .failed }.count,
                active: hostRecords.filter(\.isActive).count,
                firstSeen: hostRecords.map(\.start).min() ?? start,
                lastSeen: hostRecords.map(\.lastActivity).max() ?? start,
                timeline: timeline(of: hostRecords, from: start, to: lastSeen, buckets: buckets)
            ))
        }
        hosts.sort {
            let lhs = $0.bytesUp + $0.bytesDown
            let rhs = $1.bytesUp + $1.bytesDown
            return lhs != rhs ? lhs > rhs : $0.host < $1.host
        }

        return AgentSummary(
            agent: agent,
            session: sessionKeys.count == 1 ? records.first?.session : nil,
            sessions: sessionKeys.count,
            hosts: hosts,
            bytesUp: hosts.reduce(0) { $0 + $1.bytesUp },
            bytesDown: hosts.reduce(0) { $0 + $1.bytesDown },
            connections: hosts.reduce(0) { $0 + $1.connections },
            blockedAttempts: hosts.reduce(0) { $0 + $1.blockedAttempts },
            failed: hosts.reduce(0) { $0 + $1.failed },
            active: hosts.reduce(0) { $0 + $1.active },
            start: start,
            lastSeen: lastSeen,
            timeline: timeline(of: records, from: start, to: lastSeen, buckets: buckets)
        )
    }

    /// Bytes per bucket between `from` and `to`, both directions added together.
    public static func timeline(
        of records: [ConnectionRecord],
        from: Date,
        to: Date,
        buckets: Int
    ) -> [Int] {
        guard buckets > 0 else { return [] }
        var result = [Int](repeating: 0, count: buckets)
        let span = max(1, to.timeIntervalSince(from))
        for record in records {
            let offset = record.start.timeIntervalSince(from)
            for sample in record.samples {
                let position = (offset + Double(sample.t)) / span
                let bucket = min(buckets - 1, max(0, Int(position * Double(buckets))))
                result[bucket] += sample.up + sample.down
            }
        }
        return result
    }

    /// The records as they stood at `date`. Used to replay a recorded session.
    public static func replay(_ records: [ConnectionRecord], at date: Date) -> [ConnectionRecord] {
        records.compactMap { $0.state(at: date) }
    }
}
