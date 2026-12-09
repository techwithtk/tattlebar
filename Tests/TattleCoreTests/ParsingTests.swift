import Foundation
import Testing
@testable import TattleCore

@Suite("CONNECT and request parsing")
struct ParsingTests {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    @Test("CONNECT host:port is parsed into a tunnel target")
    func connectTarget() throws {
        let raw = "CONNECT api.anthropic.com:443 HTTP/1.1\r\nHost: api.anthropic.com:443\r\nProxy-Authorization: Basic Y2xhdWRlOmFiYzEyMw==\r\n\r\n"
        let parsed = try #require(try HTTPHeadParser.parse(data(raw)))
        #expect(parsed.head.method == "CONNECT")
        #expect(parsed.head.target == "api.anthropic.com:443")
        #expect(parsed.consumed == raw.utf8.count)
        #expect(try HTTPHeadParser.target(of: parsed.head) == .connect(host: "api.anthropic.com", port: 443))
        #expect(parsed.head.value(for: "proxy-authorization") == "Basic Y2xhdWRlOmFiYzEyMw==")
    }

    @Test("an incomplete head returns nil until the blank line arrives")
    func incompleteHead() throws {
        #expect(try HTTPHeadParser.parse(data("CONNECT example.com:443 HTTP/1.1\r\nHost: example.com")) == nil)
        #expect(try HTTPHeadParser.parse(Data()) == nil)
    }

    @Test("bytes after the head are not consumed")
    func consumedStopsAtBlankLine() throws {
        let head = "CONNECT example.com:443 HTTP/1.1\r\n\r\n"
        let parsed = try #require(try HTTPHeadParser.parse(data(head + "\u{16}\u{03}\u{01}TLS-BYTES")))
        #expect(parsed.consumed == head.utf8.count)
    }

    @Test("a sliced buffer with a non-zero start index parses the same")
    func slicedData() throws {
        let full = data("XXXXCONNECT example.com:8443 HTTP/1.1\r\n\r\nrest")
        let slice = full.dropFirst(4)
        let parsed = try #require(try HTTPHeadParser.parse(slice))
        #expect(parsed.consumed == "CONNECT example.com:8443 HTTP/1.1\r\n\r\n".utf8.count)
        #expect(try HTTPHeadParser.target(of: parsed.head) == .connect(host: "example.com", port: 8443))
    }

    @Test("host is lowercased and a trailing dot is dropped")
    func hostNormalised() throws {
        let parsed = try HTTPHeadParser.parseAuthority("API.Example.COM.:443", defaultPort: nil)
        #expect(parsed.host == "api.example.com")
        #expect(parsed.port == 443)
    }

    @Test("bracketed IPv6 targets are accepted")
    func ipv6() throws {
        let parsed = try HTTPHeadParser.parseAuthority("[2606:4700::1111]:443", defaultPort: nil)
        #expect(parsed.host == "2606:4700::1111")
        #expect(parsed.port == 443)
    }

    @Test("CONNECT without a port, with a bad port, or with a bad host is rejected")
    func badAuthorities() {
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("example.com", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("example.com:0", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("example.com:70000", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("exa mple.com:443", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("evil.com/path:443", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority(":443", defaultPort: nil) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parseAuthority("::1:443", defaultPort: nil) }
    }

    @Test("absolute-form http requests give host, port and path")
    func absoluteForm() throws {
        let head = HTTPRequestHead(method: "GET", target: "http://Example.com/a/b?c=1#frag")
        #expect(try HTTPHeadParser.target(of: head) == .http(host: "example.com", port: 80, path: "/a/b?c=1"))
        let withPort = HTTPRequestHead(method: "POST", target: "http://user:pw@example.com:8080")
        #expect(try HTTPHeadParser.target(of: withPort) == .http(host: "example.com", port: 8080, path: "/"))
        let queryOnly = HTTPRequestHead(method: "GET", target: "http://example.com?x=1")
        #expect(try HTTPHeadParser.target(of: queryOnly) == .http(host: "example.com", port: 80, path: "/?x=1"))
    }

    @Test("origin-form requests are for the proxy itself")
    func originForm() throws {
        let head = HTTPRequestHead(method: "GET", target: "/__tattle/ping")
        #expect(try HTTPHeadParser.target(of: head) == .local(path: "/__tattle/ping"))
    }

    @Test("https without CONNECT is refused: the proxy never terminates TLS")
    func httpsAbsoluteFormUnsupported() {
        let head = HTTPRequestHead(method: "GET", target: "https://example.com/")
        #expect(throws: HTTPParseError.unsupported("https request without CONNECT")) {
            try HTTPHeadParser.target(of: head)
        }
    }

    @Test("garbage and oversized heads are rejected")
    func malformed() {
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parse(data("NOT A REQUEST\r\n\r\n")) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parse(data("GET / HTTP/1.1\r\nnocolon\r\n\r\n")) }
        #expect(throws: HTTPParseError.self) { try HTTPHeadParser.parse(data("GET / SPDY/3\r\n\r\n")) }
        let huge = Data(repeating: 0x41, count: HTTPHeadParser.maxHeadBytes + 1)
        #expect(throws: HTTPParseError.tooLarge) { try HTTPHeadParser.parse(huge) }
    }

    @Test("plain-HTTP requests are rewritten for the origin and the label never leaves the machine")
    func originRequestRewrite() throws {
        let head = HTTPRequestHead(
            method: "GET",
            target: "http://example.com/x",
            headers: [
                HTTPHeader(name: "Host", value: "example.com"),
                HTTPHeader(name: "Proxy-Authorization", value: "Basic Y2xhdWRlOmFiYw=="),
                HTTPHeader(name: "Proxy-Connection", value: "Keep-Alive"),
                HTTPHeader(name: "Accept", value: "*/*"),
            ]
        )
        let bytes = ProxyServer.originRequest(head: head, host: "example.com", port: 80, path: "/x")
        let text = try #require(String(data: bytes, encoding: .utf8))
        #expect(text.hasPrefix("GET /x HTTP/1.1\r\n"))
        #expect(text.contains("Host: example.com\r\n"))
        #expect(text.contains("Accept: */*\r\n"))
        #expect(text.contains("Connection: close\r\n"))
        #expect(!text.lowercased().contains("proxy-authorization"))
        #expect(!text.lowercased().contains("proxy-connection"))
        #expect(text.hasSuffix("\r\n\r\n"))
    }
}

@Suite("Label attribution")
struct AttributionTests {
    private func basic(_ userInfo: String) -> String {
        "Basic " + Data(userInfo.utf8).base64EncodedString()
    }

    @Test("label and session come from the proxy URL's user and password")
    func labelAndSession() {
        let attribution = AttributionParser.resolve(proxyAuthorization: basic("claude:3f9a12c4"))
        #expect(attribution == Attribution(agent: "claude", session: "3f9a12c4"))
    }

    @Test("a label without a session works")
    func labelOnly() {
        #expect(AttributionParser.resolve(proxyAuthorization: basic("codex")) == Attribution(agent: "codex"))
        #expect(AttributionParser.resolve(proxyAuthorization: basic("codex:")) == Attribution(agent: "codex"))
    }

    @Test("no header, a wrong scheme or broken base64 falls back to unlabeled")
    func fallback() {
        #expect(AttributionParser.resolve(proxyAuthorization: nil).agent == "unlabeled")
        #expect(AttributionParser.resolve(proxyAuthorization: "Bearer abc").agent == "unlabeled")
        #expect(AttributionParser.resolve(proxyAuthorization: "Basic !!!not-base64!!!").agent == "unlabeled")
        #expect(AttributionParser.resolve(proxyAuthorization: basic(":only-password")).agent == "unlabeled")
    }

    @Test("the scheme name is not case sensitive")
    func schemeCase() {
        let encoded = Data("gemini:s1".utf8).base64EncodedString()
        #expect(AttributionParser.resolve(proxyAuthorization: "basic \(encoded)").agent == "gemini")
        #expect(AttributionParser.resolve(proxyAuthorization: "BASIC   \(encoded)").agent == "gemini")
    }

    @Test("labels are sanitised before they reach the UI or the disk")
    func sanitising() {
        #expect(AttributionParser.sanitize("Claude Code!") == "claude-code")
        #expect(AttributionParser.sanitize("../../etc/passwd") == "..-..-etc-passwd")
        #expect(AttributionParser.sanitize("<script>") == "script")
        #expect(AttributionParser.sanitize("   ") == nil)
        #expect(AttributionParser.sanitize(String(repeating: "a", count: 100))?.count == 40)
    }

    @Test("a per-agent listener labels everything on its port")
    func listenerIdentity() {
        let listener = ListenerIdentity(label: "cursor-agent", session: "sess9")
        #expect(
            AttributionParser.resolve(proxyAuthorization: nil, listener: listener)
                == Attribution(agent: "cursor-agent", session: "sess9")
        )
        // The port wins over whatever the client claims.
        #expect(
            AttributionParser.resolve(proxyAuthorization: basic("claude:other"), listener: listener)
                == Attribution(agent: "cursor-agent", session: "sess9")
        )
    }

    @Test("known agents get a display name, unknown labels are shown as they are")
    func displayNames() {
        #expect(AgentNames.display(for: "claude") == "Claude Code")
        #expect(AgentNames.display(for: "my-script") == "my-script")
    }
}
