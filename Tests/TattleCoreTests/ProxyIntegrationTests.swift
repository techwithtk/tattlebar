import Foundation
import Network
import Testing
@testable import TattleCore

/// A tiny HTTP origin on loopback. It answers every request with a fixed body
/// and remembers the request heads it received.
final class TestOrigin: @unchecked Sendable {
    let body: Data
    private(set) var port: UInt16 = 0
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.origin")
    private let lock = NSLock()
    private var heads: [String] = []

    var receivedHeads: [String] {
        lock.lock()
        defer { lock.unlock() }
        return heads
    }

    init(body: String = String(repeating: "tattle-origin-body ", count: 200)) throws {
        self.body = Data(body.utf8)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(data: buffer.subdata(in: buffer.startIndex..<range.lowerBound), encoding: .utf8) ?? ""
                self.lock.lock()
                self.heads.append(head)
                self.lock.unlock()
                var response = Data("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(self.body.count)\r\nConnection: close\r\n\r\n".utf8)
                response.append(self.body)
                connection.send(content: response, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.read(connection, buffer: buffer)
            }
        }
    }

    func stop() { listener.cancel() }
}

struct CurlResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
}

/// Runs the system curl. Proxy variables from the environment are removed so only `-x` applies.
func runCurl(_ arguments: [String]) -> CurlResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    process.arguments = ["-sS", "--max-time", "15", "--noproxy", ""] + arguments
    var environment = ProcessInfo.processInfo.environment
    for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy"] {
        environment[key] = nil
    }
    process.environment = environment
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do {
        try process.run()
    } catch {
        return CurlResult(exitCode: -1, stdout: "", stderr: "\(error)")
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    let errData = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return CurlResult(
        exitCode: process.terminationStatus,
        stdout: String(data: outData, encoding: .utf8) ?? "",
        stderr: String(data: errData, encoding: .utf8) ?? ""
    )
}

/// Polls until `condition` holds or two seconds pass.
func eventually(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(2)
    while Date() < deadline {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.02)
    }
    return condition()
}

/// A running proxy with its own store, rules and control API, on a random loopback port.
final class Harness {
    let store = TrafficStore()
    let rules = BlockRules()
    let server: ProxyServer
    let api: ControlAPI
    let origin: TestOrigin
    let port: UInt16
    let token = "test-token-0123456789"

    init() throws {
        origin = try TestOrigin()
        let proxy = ProxyServer(store: store, rules: rules)
        server = proxy
        api = ControlAPI(store: store, rules: rules, knownHosts: KnownHosts(), token: token) { identity in
            try? proxy.start(port: 0, identity: identity)
        }
        proxy.controlHandler = { [api] head, port in api.handle(head, listenerPort: port) }
        rules.onChange = { [rules] _ in
            proxy.dropConnections { rules.isBlocked($0) }
        }
        port = try proxy.start(port: 0)
    }

    func proxyURL(_ userInfo: String? = nil) -> String {
        "http://" + (userInfo.map { $0 + "@" } ?? "") + "127.0.0.1:\(port)"
    }

    deinit {
        server.stop()
        origin.stop()
    }
}

@Suite("Proxy, end to end with curl -x")
struct ProxyIntegrationTests {
    @Test("a CONNECT tunnel records host, label, session and byte counts")
    func connectTunnel() throws {
        let h = try Harness()
        let result = runCurl(["-p", "-x", h.proxyURL("claude:sess0001"), "http://127.0.0.1:\(h.origin.port)/hello"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(result.stdout == String(data: h.origin.body, encoding: .utf8))

        #expect(eventually { h.store.records().first?.outcome == .closed })
        let records = h.store.records()
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.agent == "claude")
        #expect(record.session == "sess0001")
        #expect(record.host == "127.0.0.1")
        #expect(record.port == Int(h.origin.port))
        #expect(record.kind == .connect)
        #expect(record.bytesUp > 0)
        // Down = response head + body, so at least the body.
        #expect(record.bytesDown >= h.origin.body.count)
        #expect(record.bytesDown < h.origin.body.count + 400)
        #expect(record.samples.reduce(0) { $0 + $1.up } == record.bytesUp)
        #expect(record.samples.reduce(0) { $0 + $1.down } == record.bytesDown)

        // The origin saw the tunnelled request untouched: no proxy headers inside a tunnel.
        let head = try #require(h.origin.receivedHeads.first)
        #expect(head.hasPrefix("GET /hello HTTP/1.1"))
        #expect(!head.lowercased().contains("proxy-authorization"))
        // Bytes up equal exactly what the origin received (head + blank line; a GET has no body).
        #expect(record.bytesUp == head.utf8.count + 4)
    }

    @Test("a plain-HTTP request is forwarded, counted, and stripped of the label")
    func plainHTTP() throws {
        let h = try Harness()
        let result = runCurl(["-x", h.proxyURL("codex:sess0002"), "http://127.0.0.1:\(h.origin.port)/plain?x=1"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(result.stdout == String(data: h.origin.body, encoding: .utf8))

        #expect(eventually { h.store.records().first?.outcome == .closed })
        let record = try #require(h.store.records().first)
        #expect(record.agent == "codex")
        #expect(record.session == "sess0002")
        #expect(record.host == "127.0.0.1")
        #expect(record.kind == .http)
        #expect(record.bytesUp > 0)
        #expect(record.bytesDown >= h.origin.body.count)

        let head = try #require(h.origin.receivedHeads.first)
        #expect(head.hasPrefix("GET /plain?x=1 HTTP/1.1"))
        #expect(!head.lowercased().contains("proxy-authorization"))
        #expect(!head.contains("codex"))
        #expect(record.bytesUp == head.utf8.count + 4)
    }

    @Test("without a label the traffic is recorded as unlabeled")
    func unlabeled() throws {
        let h = try Harness()
        let result = runCurl(["-p", "-x", h.proxyURL(), "http://127.0.0.1:\(h.origin.port)/"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(eventually { h.store.records().first?.outcome == .closed })
        #expect(h.store.records().first?.agent == "unlabeled")
        #expect(h.store.records().first?.session == nil)
    }

    @Test("a blocked host is refused with 403, never contacted, and the attempt is recorded")
    func blockedHost() throws {
        let h = try Harness()
        h.rules.block("localhost")

        // Same origin, reached under the blocked name: refused.
        let blocked = runCurl(["-p", "-x", h.proxyURL("claude:s1"), "-o", "/dev/null", "-w", "%{http_connect}", "http://localhost:\(h.origin.port)/secret"])
        #expect(blocked.exitCode != 0)
        #expect(blocked.stdout == "403")
        let blockedPlain = runCurl(["-x", h.proxyURL("claude:s1"), "-o", "/dev/null", "-w", "%{http_code}", "http://localhost:\(h.origin.port)/secret"])
        #expect(blockedPlain.stdout == "403")
        #expect(h.origin.receivedHeads.isEmpty)  // nothing reached the origin

        // The allowed name still works.
        let allowed = runCurl(["-p", "-x", h.proxyURL("claude:s1"), "http://127.0.0.1:\(h.origin.port)/ok"])
        #expect(allowed.exitCode == 0, "curl: \(allowed.stderr)")
        #expect(h.origin.receivedHeads.count == 1)

        #expect(eventually { h.store.records().filter { $0.outcome == .closed }.count == 1 })
        let records = h.store.records()
        let refused = records.filter { $0.outcome == .blocked }
        #expect(refused.count == 2)
        #expect(refused.allSatisfy { $0.host == "localhost" && $0.bytesUp == 0 && $0.bytesDown == 0 && $0.agent == "claude" })

        // Unblock and it goes through.
        h.rules.unblock("localhost")
        let after = runCurl(["-p", "-x", h.proxyURL("claude:s1"), "http://localhost:\(h.origin.port)/now-ok"])
        #expect(after.exitCode == 0, "curl: \(after.stderr)")
    }

    @Test("the per-agent port fallback labels traffic that carries no label")
    func perAgentPort() throws {
        let h = try Harness()
        let agentPort = try h.server.start(port: 0, identity: ListenerIdentity(label: "gemini", session: "sess0003"))
        #expect(agentPort != h.port)
        let result = runCurl(["-p", "-x", "http://127.0.0.1:\(agentPort)", "http://127.0.0.1:\(h.origin.port)/"])
        #expect(result.exitCode == 0, "curl: \(result.stderr)")
        #expect(eventually { h.store.records().first?.outcome == .closed })
        #expect(h.store.records().first?.agent == "gemini")
        #expect(h.store.records().first?.session == "sess0003")
    }

    @Test("an unreachable host gives 502 and is recorded as failed")
    func unreachable() throws {
        let h = try Harness()
        // Nothing listens on the origin's port once it is stopped.
        let deadPort = h.origin.port
        h.origin.stop()
        Thread.sleep(forTimeInterval: 0.2)
        let result = runCurl(["-p", "-x", h.proxyURL("claude:s1"), "-o", "/dev/null", "-w", "%{http_connect}", "http://127.0.0.1:\(deadPort)/"])
        #expect(result.stdout == "502")
        #expect(eventually { h.store.records().first?.outcome == .failed })
        #expect(h.store.records().first?.bytesUp == 0)
    }

    @Test("the proxy listens on loopback only")
    func loopbackOnly() throws {
        let h = try Harness()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-iTCP:\(h.port)", "-sTCP:LISTEN"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        #expect(output.contains("127.0.0.1:\(h.port)"), "lsof: \(output)")
        #expect(!output.contains("*:\(h.port)"))
        #expect(!output.contains("[::]:\(h.port)"))
    }

    @Test("control API: ping is open, everything else needs the token and a loopback Host")
    func controlAPI() throws {
        let h = try Harness()
        let base = "http://127.0.0.1:\(h.port)"

        let ping = runCurl(["\(base)/__tattle/ping"])
        #expect(ping.exitCode == 0, "curl: \(ping.stderr)")
        #expect(ping.stdout.contains("\"app\" : \"TattleBar\""))

        let noToken = runCurl(["-o", "/dev/null", "-w", "%{http_code}", "\(base)/__tattle/summary"])
        #expect(noToken.stdout == "401")
        let wrongToken = runCurl(["-o", "/dev/null", "-w", "%{http_code}", "-H", "X-Tattle-Token: nope", "\(base)/__tattle/summary"])
        #expect(wrongToken.stdout == "401")
        let rebinding = runCurl(["-o", "/dev/null", "-w", "%{http_code}", "-H", "Host: evil.example", "-H", "X-Tattle-Token: \(h.token)", "\(base)/__tattle/summary"])
        #expect(rebinding.stdout == "403")
        let notControl = runCurl(["-o", "/dev/null", "-w", "%{http_code}", "\(base)/"])
        #expect(notControl.stdout == "404")

        // Record one connection, then read it back through the API.
        _ = runCurl(["-p", "-x", h.proxyURL("claude:sessapi1"), "http://127.0.0.1:\(h.origin.port)/"])
        #expect(eventually { h.store.records().first?.outcome == .closed })
        let summary = runCurl(["-H", "X-Tattle-Token: \(h.token)", "\(base)/__tattle/summary?session=sessapi1"])
        let decoded = try ControlAPI.decoder().decode(SummaryDTO.self, from: Data(summary.stdout.utf8))
        #expect(decoded.agents.count == 1)
        #expect(decoded.agents.first?.agent == "claude")
        #expect(decoded.agents.first?.displayName == "Claude Code")
        #expect(decoded.agents.first?.hosts.first?.host == "127.0.0.1")
        #expect((decoded.agents.first?.bytesUp ?? 0) > 0)

        let receipt = runCurl(["-H", "X-Tattle-Token: \(h.token)", "\(base)/__tattle/receipt.md?session=sessapi1"])
        #expect(receipt.stdout.contains("# TattleBar session receipt"))
        #expect(receipt.stdout.contains("`127.0.0.1`"))

        // Block through the API, then the proxy refuses.
        let block = runCurl(["-X", "POST", "-H", "X-Tattle-Token: \(h.token)", "\(base)/__tattle/block?host=localhost"])
        #expect(block.stdout.contains("localhost"))
        #expect(h.rules.isBlocked("localhost"))
        let refused = runCurl(["-p", "-x", h.proxyURL("claude:sessapi1"), "-o", "/dev/null", "-w", "%{http_connect}", "http://localhost:\(h.origin.port)/"])
        #expect(refused.stdout == "403")

        // Ask for a per-agent port through the API.
        let listener = runCurl(["-X", "POST", "-H", "X-Tattle-Token: \(h.token)", "\(base)/__tattle/listener?label=Cursor%20Agent&session=p1"])
        let allocated = try ControlAPI.decoder().decode(ListenerDTO.self, from: Data(listener.stdout.utf8))
        #expect(allocated.label == "cursor-agent")
        #expect(h.server.ports.contains(allocated.port))
    }

    @Test("blocking a host drops tunnels that are already open to it")
    func blockDropsOpenTunnels() throws {
        let h = try Harness()
        // Open a tunnel and hold it without sending a request.
        let connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: h.port)!, using: .tcp)
        let established = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "test.client")
        connection.stateUpdateHandler = { state in
            if case .ready = state {
                let request = "CONNECT 127.0.0.1:\(h.origin.port) HTTP/1.1\r\nHost: 127.0.0.1:\(h.origin.port)\r\n\r\n"
                connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                    if let data, String(data: data, encoding: .utf8)?.hasPrefix("HTTP/1.1 200") == true {
                        established.signal()
                    }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, isComplete, error in
                        if isComplete || error != nil { closed.signal() }
                    }
                }
            }
        }
        connection.start(queue: queue)
        #expect(established.wait(timeout: .now() + 5) == .success)
        #expect(h.store.records().first?.outcome == .open)

        h.rules.block("127.0.0.1")
        #expect(closed.wait(timeout: .now() + 5) == .success)
        #expect(eventually { h.store.records().first?.outcome == .closed })
        #expect(h.store.records().first?.note == "host blocked")
        connection.cancel()
    }
}

@Suite("Known-hosts data file")
struct KnownHostsTests {
    /// `data/known-hosts.json` at the repository root.
    static var dataFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("data/known-hosts.json")
    }

    @Test("the shipped data file loads")
    func loads() throws {
        let known = try KnownHosts(contentsOf: Self.dataFile)
        #expect(!known.hosts.isEmpty)
    }

    @Test("every entry has a source: an official page, or an observation with a date")
    func everyEntryIsSourced() throws {
        let known = try KnownHosts(contentsOf: Self.dataFile)
        let categories: Set<String> = [
            "telemetry", "analytics", "error-reporting", "feature-flags", "model-api", "auth", "updates", "observed", "other",
        ]
        for entry in known.hosts {
            #expect(!entry.pattern.isEmpty)
            #expect(!entry.name.isEmpty, "\(entry.pattern)")
            #expect(!entry.description.isEmpty, "\(entry.pattern)")
            #expect(categories.contains(entry.category), "\(entry.pattern): \(entry.category)")
            #expect(entry.source.date?.count == 10, "\(entry.pattern): date")
            switch entry.source.kind {
            case "official-docs":
                #expect(entry.source.url?.hasPrefix("https://") == true, "\(entry.pattern): url")
            case "observed":
                // An observation alone never justifies calling a host telemetry.
                #expect(entry.category == "observed", "\(entry.pattern): observed entries claim no purpose")
            default:
                Issue.record("\(entry.pattern): unknown source kind \(entry.source.kind)")
            }
        }
        #expect(Set(known.hosts.map(\.pattern)).count == known.hosts.count, "duplicate patterns")
    }

    @Test("the most specific pattern wins")
    func specificity() {
        func entry(_ pattern: String, _ category: String) -> KnownHost {
            KnownHost(pattern: pattern, name: pattern, category: category, description: "d", source: .init(kind: "official-docs", url: "https://x", date: "2026-12-08"))
        }
        let known = KnownHosts(hosts: [
            entry("*.example.com", "other"),
            entry("*.ingest.example.com", "error-reporting"),
            entry("api.example.com", "model-api"),
        ])
        #expect(known.lookup("api.example.com")?.category == "model-api")
        #expect(known.lookup("o1.ingest.example.com")?.category == "error-reporting")
        #expect(known.lookup("www.example.com")?.category == "other")
        #expect(known.lookup("example.com") == nil)
        #expect(known.isTelemetry("o1.ingest.example.com"))
        #expect(!known.isTelemetry("api.example.com"))
        #expect(!known.isTelemetry("unknown.test"))
    }
}
