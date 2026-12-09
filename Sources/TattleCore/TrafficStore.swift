import Foundation

/// The accounting ledger. The proxy reports into it; the UI and the CLI read from it.
/// Safe to call from any thread.
public final class TrafficStore: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [ConnectionRecord] = []
    private var index: [UUID: Int] = [:]
    private let storage: Storage?
    private let clock: () -> Date

    /// Called after every change, on whatever thread made it. Keep it cheap.
    public var onChange: (() -> Void)?

    public init(storage: Storage? = nil, clock: @escaping () -> Date = { Date() }) {
        self.storage = storage
        self.clock = clock
    }

    /// How many past connections are kept in memory. The file on disk keeps everything.
    public static let historyLimit = 20_000

    /// Reads finished connections back from disk. Call once at start.
    public func loadPersisted() {
        guard let storage else { return }
        let loaded = Array(storage.loadRecords().suffix(TrafficStore.historyLimit))
        lock.lock()
        all = loaded
        rebuildIndex()
        lock.unlock()
        onChange?()
    }

    /// Replaces everything in memory. Used by replay and by tests.
    public func replaceAll(_ records: [ConnectionRecord]) {
        lock.lock()
        all = records
        rebuildIndex()
        lock.unlock()
        onChange?()
    }

    private func rebuildIndex() {
        index = [:]
        for (offset, record) in all.enumerated() { index[record.id] = offset }
    }

    /// A connection to `host` was allowed and is being opened.
    @discardableResult
    public func open(attribution: Attribution, host: String, port: Int, kind: ConnectionKind) -> UUID {
        let record = ConnectionRecord(
            agent: attribution.agent,
            session: attribution.session,
            host: host,
            port: port,
            kind: kind,
            start: clock()
        )
        lock.lock()
        index[record.id] = all.count
        all.append(record)
        lock.unlock()
        onChange?()
        return record.id
    }

    public func addBytes(id: UUID, up: Int = 0, down: Int = 0) {
        guard up > 0 || down > 0 else { return }
        let now = clock()
        lock.lock()
        if let offset = index[id] {
            all[offset].add(up: up, down: down, at: now)
        }
        lock.unlock()
        onChange?()
    }

    /// The connection ended. Finished connections are written to disk.
    public func close(id: UUID, outcome: ConnectionOutcome = .closed, note: String? = nil) {
        let now = clock()
        lock.lock()
        var finished: ConnectionRecord?
        if let offset = index[id], all[offset].end == nil {
            all[offset].end = now
            all[offset].outcome = outcome
            if let note { all[offset].note = note }
            finished = all[offset]
        }
        lock.unlock()
        if let finished {
            storage?.append(finished)
            onChange?()
        }
    }

    /// A block rule refused this connection. Nothing was sent to the host.
    @discardableResult
    public func recordBlocked(attribution: Attribution, host: String, port: Int, kind: ConnectionKind) -> UUID {
        let now = clock()
        let record = ConnectionRecord(
            agent: attribution.agent,
            session: attribution.session,
            host: host,
            port: port,
            kind: kind,
            start: now,
            end: now,
            outcome: .blocked
        )
        lock.lock()
        index[record.id] = all.count
        all.append(record)
        lock.unlock()
        storage?.append(record)
        onChange?()
        return record.id
    }

    /// Closes everything still open. Call before quitting so open tunnels reach disk.
    public func closeAllOpen(note: String? = "proxy stopped") {
        lock.lock()
        let open = all.filter { $0.end == nil }.map(\.id)
        lock.unlock()
        for id in open { close(id: id, outcome: .closed, note: note) }
        storage?.flush()
    }

    public func records() -> [ConnectionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return all
    }

    public func record(id: UUID) -> ConnectionRecord? {
        lock.lock()
        defer { lock.unlock() }
        return index[id].map { all[$0] }
    }

    /// Forgets everything, in memory and on disk.
    public func clear() {
        lock.lock()
        let open = all.filter { $0.end == nil }
        all = open
        rebuildIndex()
        lock.unlock()
        storage?.clearRecords()
        onChange?()
    }
}
