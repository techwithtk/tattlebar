import Foundation

public struct HTTPHeader: Equatable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// The request line and headers of one HTTP/1.x request. The body is never parsed.
public struct HTTPRequestHead: Equatable, Sendable {
    public var method: String
    public var target: String
    public var version: String
    public var headers: [HTTPHeader]

    public init(method: String, target: String, version: String = "HTTP/1.1", headers: [HTTPHeader] = []) {
        self.method = method
        self.target = target
        self.version = version
        self.headers = headers
    }

    /// First header with this name, compared without case.
    public func value(for name: String) -> String? {
        let wanted = name.lowercased()
        return headers.first { $0.name.lowercased() == wanted }?.value
    }
}

/// What a request asks the proxy to do.
public enum ProxyTarget: Equatable, Sendable {
    /// `CONNECT host:port`: open an opaque tunnel. TLS stays encrypted end to end.
    case connect(host: String, port: Int)
    /// `GET http://host/path`: forward one plain-HTTP request.
    case http(host: String, port: Int, path: String)
    /// `GET /path`: a request addressed to the proxy itself (the local control API).
    case local(path: String)
}

public enum HTTPParseError: Error, Equatable {
    case tooLarge
    case malformed(String)
    case unsupported(String)
}

public enum HTTPHeadParser {
    public static let maxHeadBytes = 64 * 1024
    private static let terminator = Data([13, 10, 13, 10])

    /// Parses a request head from the start of `data`.
    /// Returns nil while the blank line that ends the head has not arrived yet.
    /// `consumed` is the number of bytes of `data` the head used, terminator included.
    public static func parse(_ data: Data) throws -> (head: HTTPRequestHead, consumed: Int)? {
        guard let range = data.range(of: terminator) else {
            if data.count > maxHeadBytes { throw HTTPParseError.tooLarge }
            return nil
        }
        let headBytes = data.subdata(in: data.startIndex..<range.lowerBound)
        if headBytes.count > maxHeadBytes { throw HTTPParseError.tooLarge }
        guard let text = String(data: headBytes, encoding: .utf8) ?? String(data: headBytes, encoding: .isoLatin1) else {
            throw HTTPParseError.malformed("head is not text")
        }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { throw HTTPParseError.malformed("empty head") }
        let requestLine = lines.removeFirst()
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else {
            throw HTTPParseError.malformed("request line")
        }
        var headers: [HTTPHeader] = []
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                throw HTTPParseError.malformed("header without colon")
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { throw HTTPParseError.malformed("empty header name") }
            headers.append(HTTPHeader(name: name, value: value))
        }
        let head = HTTPRequestHead(
            method: String(parts[0]).uppercased(),
            target: String(parts[1]),
            version: String(parts[2]),
            headers: headers
        )
        return (head, data.distance(from: data.startIndex, to: range.upperBound))
    }

    /// Works out where the request wants to go.
    public static func target(of head: HTTPRequestHead) throws -> ProxyTarget {
        if head.method == "CONNECT" {
            let (host, port) = try parseAuthority(head.target, defaultPort: nil)
            return .connect(host: host, port: port)
        }
        let target = head.target
        if target.hasPrefix("/") {
            return .local(path: target)
        }
        let lower = target.lowercased()
        if lower.hasPrefix("http://") {
            let rest = target.dropFirst("http://".count)
            let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
            let authority = String(rest[..<authorityEnd])
            var path = String(rest[authorityEnd...])
            if path.isEmpty { path = "/" }
            if path.hasPrefix("?") { path = "/" + path }
            if let hash = path.firstIndex(of: "#") { path = String(path[..<hash]) }
            let (host, port) = try parseAuthority(authority, defaultPort: 80)
            return .http(host: host, port: port, path: path)
        }
        if lower.hasPrefix("https://") {
            // A client that wants TLS must use CONNECT. This proxy never terminates TLS.
            throw HTTPParseError.unsupported("https request without CONNECT")
        }
        throw HTTPParseError.malformed("request target")
    }

    /// Splits `host:port`, `[v6]:port` or `user@host:port`. The host comes back lowercased.
    public static func parseAuthority(_ raw: String, defaultPort: Int?) throws -> (host: String, port: Int) {
        var text = raw
        if let at = text.lastIndex(of: "@") {
            text = String(text[text.index(after: at)...])
        }
        var host: String
        var portText: String?
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else {
                throw HTTPParseError.malformed("unclosed bracket in host")
            }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            if rest.hasPrefix(":") {
                portText = String(rest.dropFirst())
            } else if !rest.isEmpty {
                throw HTTPParseError.malformed("text after bracketed host")
            }
        } else if let colon = text.lastIndex(of: ":") {
            host = String(text[..<colon])
            portText = String(text[text.index(after: colon)...])
            if host.contains(":") {
                throw HTTPParseError.malformed("IPv6 host needs brackets")
            }
        } else {
            host = text
        }
        let port: Int
        if let portText {
            guard let parsed = Int(portText), (1...65535).contains(parsed) else {
                throw HTTPParseError.malformed("port")
            }
            port = parsed
        } else if let defaultPort {
            port = defaultPort
        } else {
            throw HTTPParseError.malformed("missing port")
        }
        host = host.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-._:%")
        guard !host.isEmpty, host.count <= 253, host.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw HTTPParseError.malformed("host")
        }
        return (host, port)
    }
}
