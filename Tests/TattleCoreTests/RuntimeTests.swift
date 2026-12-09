import Foundation
import Testing
@testable import TattleCore

@Suite("Runtime: per-session ports and the runtime file")
struct RuntimeTests {
    @Test("start writes runtime.json, the control client finds it, stop removes it")
    func lifecycle() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let runtime = try ProxyRuntime(directory: directory)
        let info = try runtime.start(preferredPort: 0)
        #expect(info.port != 0)
        #expect(info.token.count == 32)
        let onDisk = try #require(runtime.storage.readRuntime())
        #expect(onDisk.port == info.port)
        #expect(onDisk.token == info.token)
        #expect(onDisk.pid == ProcessInfo.processInfo.processIdentifier)
        // The file keeps milliseconds; the in-memory date is finer.
        #expect(abs(onDisk.startedAt.timeIntervalSince(info.startedAt)) < 0.002)
        #expect(ProxyRuntime.running(in: directory)?.port == info.port)
        #expect(ControlClient(runtime: info).ping()?.app == "TattleBar")

        runtime.stop()
        #expect(runtime.storage.readRuntime() == nil)
        #expect(ProxyRuntime.running(in: directory) == nil)
    }

    @Test("a session port attributes traffic that carries no label at all, then closes")
    func sessionPort() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = try TestOrigin()
        defer { origin.stop() }
        let runtime = try ProxyRuntime(directory: directory)
        let info = try runtime.start(preferredPort: 0)
        defer { runtime.stop() }

        let port = try #require(runtime.openSessionListener(ListenerIdentity(label: "claude", session: "run00001")))
        #expect(port != info.port)
        #expect(runtime.storage.loadListeners().map(\.port) == [port])

        // No user, no password in the proxy URL: the port alone identifies the run.
        let result = runCurl(["-p", "-x", "http://127.0.0.1:\(port)", "http://127.0.0.1:\(origin.port)/"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(eventually { runtime.store.records().first?.outcome == .closed })
        #expect(runtime.store.records().first?.agent == "claude")
        #expect(runtime.store.records().first?.session == "run00001")

        // The main port cannot be closed through this door.
        #expect(runtime.closeSessionListener(port: info.port) == false)
        #expect(runtime.closeSessionListener(port: port) == true)
        #expect(runtime.storage.loadListeners().isEmpty)
        #expect(eventually {
            runCurl(["--connect-timeout", "2", "-p", "-x", "http://127.0.0.1:\(port)", "http://127.0.0.1:\(origin.port)/"]).exitCode != 0
        })
        // The main port still works.
        #expect(ControlClient(runtime: info).ping() != nil)
    }

    @Test("session ports come back after a restart, so running agents recover")
    func restore() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let origin = try TestOrigin()
        defer { origin.stop() }

        let first = try ProxyRuntime(directory: directory)
        try first.start(preferredPort: 0)
        let port = try #require(first.openSessionListener(ListenerIdentity(label: "codex", session: "run00002")))
        first.stop()
        #expect(eventually {
            runCurl(["--connect-timeout", "2", "-p", "-x", "http://127.0.0.1:\(port)", "http://127.0.0.1:\(origin.port)/"]).exitCode != 0
        })

        let second = try ProxyRuntime(directory: directory)
        try second.start(preferredPort: 0)
        defer { second.stop() }
        #expect(second.sessionPorts.map(\.port) == [port])
        let result = runCurl(["-p", "-x", "http://127.0.0.1:\(port)", "http://127.0.0.1:\(origin.port)/"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(eventually { second.store.records().contains { $0.session == "run00002" && $0.outcome == .closed } })
        #expect(second.store.records().first { $0.session == "run00002" }?.agent == "codex")
    }

    @Test("stale session ports (older than a day) are not restored")
    func staleListeners() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try Storage(directory: directory)
        storage.saveListeners([
            SessionListener(port: 1, label: "old", session: "s", created: Date().addingTimeInterval(-90_000)),
        ])
        let runtime = try ProxyRuntime(directory: directory)
        try runtime.start(preferredPort: 0)
        defer { runtime.stop() }
        #expect(runtime.sessionPorts.isEmpty)
        #expect(storage.loadListeners().isEmpty)
    }

    @Test("history is loaded from disk on start")
    func historyLoaded() throws {
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try ProxyRuntime(directory: directory)
        try first.start(preferredPort: 0)
        let id = first.store.open(attribution: Attribution(agent: "claude", session: "h1"), host: "api.anthropic.com", port: 443, kind: .connect)
        first.store.addBytes(id: id, up: 10, down: 20)
        first.stop()  // closes the open connection and writes it

        let second = try ProxyRuntime(directory: directory)
        try second.start(preferredPort: 0)
        defer { second.stop() }
        let records = second.store.records()
        #expect(records.count == 1)
        #expect(records.first?.bytesUp == 10)
        #expect(records.first?.bytesDown == 20)
        #expect(records.first?.outcome == .closed)
    }
}
