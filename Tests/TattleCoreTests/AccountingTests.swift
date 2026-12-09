import Foundation
import Testing
@testable import TattleCore

/// A clock the test moves by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { current = start }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

func makeTempDirectory() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tattle-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Byte accounting")
struct AccountingTests {
    @Test("bytes up and down are added to the right connection")
    func addsBytes() {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let a = store.open(attribution: Attribution(agent: "claude", session: "s1"), host: "api.anthropic.com", port: 443, kind: .connect)
        let b = store.open(attribution: Attribution(agent: "claude", session: "s1"), host: "statsig.anthropic.com", port: 443, kind: .connect)
        store.addBytes(id: a, up: 1000)
        store.addBytes(id: a, down: 250)
        store.addBytes(id: b, up: 7)
        store.addBytes(id: a, up: 24)
        #expect(store.record(id: a)?.bytesUp == 1024)
        #expect(store.record(id: a)?.bytesDown == 250)
        #expect(store.record(id: b)?.bytesUp == 7)
        #expect(store.record(id: b)?.bytesDown == 0)
    }

    @Test("bytes in the same second share a sample; later bytes get a new one")
    func samples() {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let id = store.open(attribution: Attribution(agent: "claude"), host: "h.example", port: 443, kind: .connect)
        store.addBytes(id: id, up: 10)
        store.addBytes(id: id, down: 5)
        clock.advance(3.2)
        store.addBytes(id: id, up: 1)
        let record = store.record(id: id)
        #expect(record?.samples == [ByteSample(t: 0, up: 10, down: 5), ByteSample(t: 3, up: 1, down: 0)])
        #expect(record?.samples.reduce(0) { $0 + $1.up } == record?.bytesUp)
    }

    @Test("closing sets the end time and outcome once; later bytes and closes are ignored")
    func closing() {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let id = store.open(attribution: Attribution(agent: "codex"), host: "h.example", port: 443, kind: .connect)
        clock.advance(2)
        store.close(id: id)
        let end = store.record(id: id)?.end
        #expect(end == clock.now)
        #expect(store.record(id: id)?.outcome == .closed)
        clock.advance(5)
        store.close(id: id, outcome: .failed)
        #expect(store.record(id: id)?.end == end)
        #expect(store.record(id: id)?.outcome == .closed)
    }

    @Test("summaries group by agent, then host, with totals")
    func grouping() {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let claude = Attribution(agent: "claude", session: "s1")
        let codex = Attribution(agent: "codex", session: "s2")
        let a1 = store.open(attribution: claude, host: "api.anthropic.com", port: 443, kind: .connect)
        let a2 = store.open(attribution: claude, host: "api.anthropic.com", port: 443, kind: .connect)
        let a3 = store.open(attribution: claude, host: "sentry.io", port: 443, kind: .connect)
        clock.advance(1)
        let c1 = store.open(attribution: codex, host: "chatgpt.com", port: 443, kind: .connect)
        store.addBytes(id: a1, up: 4000, down: 100)
        store.addBytes(id: a2, up: 1000, down: 50)
        store.addBytes(id: a3, up: 30, down: 3)
        store.addBytes(id: c1, up: 9, down: 9)
        store.close(id: a2)

        let agents = Summarizer.agents(from: store.records(), scope: .latest)
        #expect(agents.map(\.agent) == ["codex", "claude"])  // most recently started first

        let summary = try! #require(agents.first { $0.agent == "claude" })
        #expect(summary.session == "s1")
        #expect(summary.hosts.map(\.host) == ["api.anthropic.com", "sentry.io"])  // biggest first
        #expect(summary.bytesUp == 5030)
        #expect(summary.bytesDown == 153)
        #expect(summary.connections == 3)
        #expect(summary.active == 2)
        let api = summary.hosts[0]
        #expect(api.bytesUp == 5000)
        #expect(api.bytesDown == 150)
        #expect(api.connections == 2)
        #expect(api.active == 1)
        #expect(api.timeline.reduce(0, +) == 5150)
        #expect(summary.timeline.reduce(0, +) == 5183)
    }

    @Test("latest scope shows only the newest launch; all scope adds launches up")
    func scopes() {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let old = store.open(attribution: Attribution(agent: "claude", session: "old"), host: "a.example", port: 443, kind: .connect)
        store.addBytes(id: old, up: 100)
        store.close(id: old)
        clock.advance(600)
        let new = store.open(attribution: Attribution(agent: "claude", session: "new"), host: "b.example", port: 443, kind: .connect)
        store.addBytes(id: new, up: 5)

        let latest = Summarizer.agents(from: store.records(), scope: .latest)
        #expect(latest.count == 1)
        #expect(latest[0].session == "new")
        #expect(latest[0].hosts.map(\.host) == ["b.example"])
        #expect(latest[0].bytesUp == 5)

        let all = Summarizer.agents(from: store.records(), scope: .all)
        #expect(all[0].session == nil)
        #expect(all[0].sessions == 2)
        #expect(all[0].bytesUp == 105)
        #expect(Set(all[0].hosts.map(\.host)) == ["a.example", "b.example"])

        #expect(Summarizer.session("old", from: store.records())?.bytesUp == 100)
        #expect(Summarizer.session("missing", from: store.records()) == nil)
    }

    @Test("blocked and failed attempts are counted apart from real connections")
    func blockedAndFailed() {
        let store = TrafficStore()
        let who = Attribution(agent: "gemini", session: "s")
        store.recordBlocked(attribution: who, host: "telemetry.example", port: 443, kind: .connect)
        store.recordBlocked(attribution: who, host: "telemetry.example", port: 443, kind: .connect)
        let failed = store.open(attribution: who, host: "down.example", port: 443, kind: .connect)
        store.close(id: failed, outcome: .failed, note: "no route")
        let summary = try! #require(Summarizer.agents(from: store.records(), scope: .latest).first)
        let blocked = try! #require(summary.hosts.first { $0.host == "telemetry.example" })
        #expect(blocked.connections == 0)
        #expect(blocked.blockedAttempts == 2)
        #expect(blocked.bytesUp == 0)
        #expect(summary.blockedAttempts == 2)
        #expect(summary.failed == 1)
        #expect(summary.connections == 0)
    }

    @Test("a recorded connection can be replayed to any earlier moment")
    func replay() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = ConnectionRecord(
            agent: "claude",
            host: "api.anthropic.com",
            port: 443,
            start: start,
            end: start.addingTimeInterval(10),
            bytesUp: 60,
            bytesDown: 6,
            outcome: .closed,
            samples: [ByteSample(t: 0, up: 10, down: 1), ByteSample(t: 4, up: 20, down: 2), ByteSample(t: 9, up: 30, down: 3)]
        )
        #expect(record.state(at: start.addingTimeInterval(-1)) == nil)
        let early = try! #require(record.state(at: start.addingTimeInterval(1)))
        #expect(early.bytesUp == 10)
        #expect(early.outcome == .open)
        #expect(early.end == nil)
        let middle = try! #require(record.state(at: start.addingTimeInterval(5)))
        #expect(middle.bytesUp == 30)
        #expect(middle.bytesDown == 3)
        #expect(record.state(at: start.addingTimeInterval(11)) == record)
    }

    @Test("byte and duration formatting")
    func formatting() {
        #expect(Format.bytes(0) == "0 B")
        #expect(Format.bytes(999) == "999 B")
        #expect(Format.bytes(1000) == "1.0 KB")
        #expect(Format.bytes(4_200_000) == "4.2 MB")
        #expect(Format.bytes(123_456_789) == "123 MB")
        #expect(Format.bytes(1_500_000_000) == "1.5 GB")
        #expect(Format.duration(0.2) == "under 1 s")
        #expect(Format.duration(42) == "42 s")
        #expect(Format.duration(75) == "1 min 15 s")
        #expect(Format.duration(1200) == "20 min")
        #expect(Format.duration(3900) == "1 h 5 min")
        #expect(Format.count(1, "host") == "1 host")
        #expect(Format.count(6, "host") == "6 hosts")
    }
}

@Suite("Block rules")
struct RulesTests {
    @Test("nothing is blocked by default")
    func emptyByDefault() {
        let rules = BlockRules()
        #expect(rules.hosts.isEmpty)
        #expect(!rules.isBlocked("api.anthropic.com"))
    }

    @Test("exact hosts and wildcards")
    func patterns() {
        #expect(HostPattern.matches(pattern: "sentry.io", host: "sentry.io"))
        #expect(HostPattern.matches(pattern: "Sentry.IO.", host: "sentry.io"))
        #expect(!HostPattern.matches(pattern: "sentry.io", host: "o1.ingest.sentry.io"))
        #expect(!HostPattern.matches(pattern: "sentry.io", host: "notsentry.io"))
        #expect(HostPattern.matches(pattern: "*.sentry.io", host: "o1.ingest.sentry.io"))
        #expect(!HostPattern.matches(pattern: "*.sentry.io", host: "sentry.io"))
        #expect(!HostPattern.matches(pattern: "*.sentry.io", host: "evilsentry.io"))
        #expect(!HostPattern.matches(pattern: "", host: "sentry.io"))
    }

    @Test("block and unblock change the answer and fire the callback")
    func blockUnblock() {
        let rules = BlockRules()
        var seen: [[String]] = []
        rules.onChange = { seen.append($0) }
        rules.block("Statsig.Anthropic.com")
        #expect(rules.isBlocked("statsig.anthropic.com"))
        #expect(!rules.isBlocked("api.anthropic.com"))
        rules.block("statsig.anthropic.com")  // no change, no callback
        rules.unblock("statsig.anthropic.com")
        #expect(!rules.isBlocked("statsig.anthropic.com"))
        #expect(seen == [["statsig.anthropic.com"], []])
    }

    @Test("block rules survive a restart")
    func persisted() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory)
        let rules = BlockRules(storage: storage)
        rules.block("telemetry.example")
        rules.block("*.ads.example")
        let reloaded = BlockRules(storage: try Storage(directory: directory))
        #expect(reloaded.hosts == ["*.ads.example", "telemetry.example"])
        #expect(reloaded.isBlocked("x.ads.example"))
    }
}

@Suite("Persistence")
struct PersistenceTests {
    @Test("finished connections are written as JSON lines and read back identical")
    func roundTrip() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock()
        let storage = try Storage(directory: directory)
        let store = TrafficStore(storage: storage, clock: { clock.now })
        let id = store.open(attribution: Attribution(agent: "claude", session: "s1"), host: "api.anthropic.com", port: 443, kind: .connect)
        store.addBytes(id: id, up: 1234, down: 99)
        clock.advance(2.5)
        store.addBytes(id: id, down: 1)
        let stillOpen = store.open(attribution: Attribution(agent: "claude", session: "s1"), host: "open.example", port: 443, kind: .connect)
        store.close(id: id)
        store.recordBlocked(attribution: Attribution(agent: "codex"), host: "blocked.example", port: 443, kind: .connect)
        storage.flush()

        let text = try String(contentsOf: storage.connectionsURL, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 2)  // the open connection is not on disk yet
        #expect(text.contains("\"host\":\"api.anthropic.com\""))
        #expect(text.contains("\"samples\":[[0,1234,99],[2,0,1]]"))

        let reloaded = TrafficStore(storage: try Storage(directory: directory))
        reloaded.loadPersisted()
        let records = reloaded.records()
        #expect(records.count == 2)
        #expect(records[0] == store.record(id: id))
        #expect(records[1].outcome == .blocked)
        #expect(records[1].host == "blocked.example")

        // Open tunnels reach disk when the proxy stops.
        store.closeAllOpen()
        #expect(storage.loadRecords().count == 3)
        #expect(storage.loadRecords().contains { $0.id == stillOpen && $0.note == "proxy stopped" })
    }

    @Test("a torn last line is skipped, not fatal")
    func tornLine() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory)
        let store = TrafficStore(storage: storage)
        store.close(id: store.open(attribution: Attribution(agent: "a"), host: "h.example", port: 443, kind: .connect))
        storage.flush()
        let handle = try FileHandle(forWritingTo: storage.connectionsURL)
        _ = try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"agent\":\"a\",\"host\":\"tru".utf8))
        try handle.close()
        #expect(storage.loadRecords().count == 1)
    }

    @Test("files are private to the user")
    func permissions() throws {
        let directory = makeTempDirectory().appendingPathComponent("home")
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let storage = try Storage(directory: directory)
        let store = TrafficStore(storage: storage)
        store.close(id: store.open(attribution: Attribution(agent: "a"), host: "h.example", port: 443, kind: .connect))
        storage.flush()
        try storage.writeRuntime(RuntimeInfo(port: 1, token: "t", pid: 1, version: "0", startedAt: Date()))
        func mode(_ url: URL) throws -> Int {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
        }
        #expect(try mode(directory) == 0o700)
        #expect(try mode(storage.connectionsURL) == 0o600)
        #expect(try mode(storage.runtimeURL) == 0o600)
    }

    @Test("runtime info round trip and removal")
    func runtime() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory)
        #expect(storage.readRuntime() == nil)
        let info = RuntimeInfo(port: 47113, token: Storage.makeToken(), pid: 42, version: "0.1.0", startedAt: Date(timeIntervalSince1970: 1_800_000_000.5))
        try storage.writeRuntime(info)
        #expect(storage.readRuntime() == info)
        storage.clearRuntime()
        #expect(storage.readRuntime() == nil)
        #expect(Storage.makeToken().count == 32)
        #expect(Storage.makeToken() != Storage.makeToken())
    }

    @Test("clear forgets finished connections in memory and on disk")
    func clear() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory)
        let store = TrafficStore(storage: storage)
        store.close(id: store.open(attribution: Attribution(agent: "a"), host: "h.example", port: 443, kind: .connect))
        storage.flush()
        store.clear()
        #expect(store.records().isEmpty)
        #expect(storage.loadRecords().isEmpty)
    }
}

@Suite("Receipt")
struct ReceiptTests {
    @Test("the receipt contains only recorded numbers")
    func receipt() throws {
        let clock = TestClock()
        let store = TrafficStore(clock: { clock.now })
        let who = Attribution(agent: "claude", session: "3f9a12c4")
        let api = store.open(attribution: who, host: "api.example-model.com", port: 443, kind: .connect)
        let tel = store.open(attribution: who, host: "o1.ingest.sentry.io", port: 443, kind: .connect)
        store.addBytes(id: api, up: 4_200_000, down: 1_100_000)
        store.addBytes(id: tel, up: 1_500, down: 300)
        clock.advance(1200)
        store.close(id: api)
        store.close(id: tel)

        let known = KnownHosts(hosts: [
            KnownHost(
                pattern: "*.ingest.sentry.io",
                name: "Sentry",
                category: "error-reporting",
                description: "test entry",
                source: .init(kind: "official-docs", url: "https://example.invalid", date: "2026-12-08")
            ),
        ])
        let summary = try #require(Summarizer.session("3f9a12c4", from: store.records()))
        let receipt = Receipt(summary: summary, knownHosts: known)
        #expect(receipt.headline == "Claude Code, 20 min: 2 hosts, 4.2 MB sent")
        #expect(receipt.telemetryHosts == 1)
        #expect(receipt.lines.map(\.host) == ["api.example-model.com", "o1.ingest.sentry.io"])
        #expect(receipt.lines[0].badge == nil)
        #expect(receipt.lines[1].badge == "ERROR REPORTS")

        let markdown = receipt.markdown(timeZone: TimeZone(identifier: "UTC")!)
        #expect(markdown.contains("**Claude Code, 20 min: 2 hosts, 4.2 MB sent**"))
        #expect(markdown.contains("| Session | `3f9a12c4` |"))
        #expect(markdown.contains("| `api.example-model.com` | not in the known-hosts list | 4.2 MB | 1.1 MB | 1 |"))
        #expect(markdown.contains("| `o1.ingest.sentry.io` | Sentry, error reports | 1.5 KB | 300 B | 1 |"))
        #expect(markdown.contains("| Telemetry / analytics hosts | 1 |"))
        #expect(markdown.contains("never decrypts TLS"))
    }
}
