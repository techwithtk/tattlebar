import Foundation

/// Which agent a connection belongs to, and which launch of that agent.
public struct Attribution: Equatable, Sendable {
    public var agent: String
    public var session: String?

    public init(agent: String, session: String? = nil) {
        self.agent = agent
        self.session = session
    }
}

/// A listener that only one agent uses, so every connection on it gets that agent's label.
/// This is the fallback for tools that do not send the label in `Proxy-Authorization`.
public struct ListenerIdentity: Equatable, Sendable {
    public var label: String
    public var session: String?

    public init(label: String, session: String? = nil) {
        self.label = label
        self.session = session
    }
}

/// The agent label travels in the user part of the proxy URL:
/// `http://claude:SESSION@127.0.0.1:PORT`. HTTP clients turn that into
/// `Proxy-Authorization: Basic base64("claude:SESSION")`, which this reads back.
/// Nothing is authenticated here: the "user" is a label, the "password" is a session id.
public enum AttributionParser {
    public static let unlabeled = "unlabeled"

    public static func credentials(fromProxyAuthorization value: String?) -> (user: String, password: String?)? {
        guard let value else { return nil }
        let parts = value.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "basic" else { return nil }
        let encoded = String(parts[1]).trimmingCharacters(in: .whitespaces)
        guard let data = Data(base64Encoded: encoded), let decoded = String(data: data, encoding: .utf8) else {
            return nil
        }
        if let colon = decoded.firstIndex(of: ":") {
            let password = String(decoded[decoded.index(after: colon)...])
            return (String(decoded[..<colon]), password.isEmpty ? nil : password)
        }
        return (decoded, nil)
    }

    /// Labels are shown in the UI and written to disk, so keep them boring:
    /// lowercase letters, digits, dot, dash, underscore, at most 40 characters.
    public static func sanitize(_ raw: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._-")
        var out = ""
        for character in raw.lowercased() {
            out.append(allowed.contains(character) ? character : "-")
        }
        while out.hasPrefix("-") { out.removeFirst() }
        while out.hasSuffix("-") { out.removeLast() }
        if out.count > 40 { out = String(out.prefix(40)) }
        return out.isEmpty ? nil : out
    }

    public static func resolve(proxyAuthorization: String?, listener: ListenerIdentity? = nil) -> Attribution {
        let creds = credentials(fromProxyAuthorization: proxyAuthorization)
        if let listener, let label = sanitize(listener.label) {
            let session = listener.session.flatMap(sanitize) ?? creds?.password.flatMap(sanitize)
            return Attribution(agent: label, session: session)
        }
        if let creds, let label = sanitize(creds.user) {
            return Attribution(agent: label, session: creds.password.flatMap(sanitize))
        }
        return Attribution(agent: unlabeled, session: nil)
    }
}

/// Friendly names for the labels `tattle run` picks from the command name.
public enum AgentNames {
    private static let names: [String: String] = [
        "claude": "Claude Code",
        "codex": "Codex CLI",
        "gemini": "Gemini CLI",
        "cursor-agent": "Cursor CLI",
        "aider": "Aider",
        "opencode": "opencode",
        "amp": "Amp",
        "copilot": "GitHub Copilot CLI",
        "goose": "Goose",
        "qwen": "Qwen Code",
        AttributionParser.unlabeled: "Unlabeled",
    ]

    public static func display(for label: String) -> String {
        names[label] ?? label
    }
}
