import Foundation

/// One entry of `data/known-hosts.json`.
/// Every entry carries a source. An entry is either backed by official documentation,
/// or by traffic observed on a named date, in which case it says so and claims no purpose.
public struct KnownHost: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        /// `official-docs` or `observed`.
        public var kind: String
        public var url: String?
        /// For official docs: the day the page was checked. For observed: the day of the traffic.
        public var date: String?
        public var note: String?

        public init(kind: String, url: String? = nil, date: String? = nil, note: String? = nil) {
            self.kind = kind
            self.url = url
            self.date = date
            self.note = note
        }
    }

    public var pattern: String
    /// Who runs the host, for example "Sentry".
    public var name: String
    /// `telemetry`, `analytics`, `error-reporting`, `feature-flags`, `model-api`, `auth`, `updates`, `observed`, `other`.
    public var category: String
    public var description: String
    public var source: Source

    public init(pattern: String, name: String, category: String, description: String, source: Source) {
        self.pattern = pattern
        self.name = name
        self.category = category
        self.description = description
        self.source = source
    }

    /// True for the categories that get the warning badge in the UI.
    public var isTelemetry: Bool {
        KnownHosts.telemetryCategories.contains(category)
    }

    /// Short text for the badge.
    public var badge: String {
        switch category {
        case "telemetry": return "TELEMETRY"
        case "analytics": return "ANALYTICS"
        case "error-reporting": return "ERROR REPORTS"
        case "feature-flags": return "FEATURE FLAGS"
        case "model-api": return "MODEL API"
        case "auth": return "SIGN-IN"
        case "updates": return "UPDATES"
        case "observed": return "SEEN"
        default: return category.uppercased()
        }
    }
}

public struct KnownHostsFile: Codable, Sendable {
    public var version: Int
    public var updated: String
    public var hosts: [KnownHost]
}

public struct KnownHosts: Sendable {
    public static let telemetryCategories: Set<String> = ["telemetry", "analytics", "error-reporting"]
    public static let fileName = "known-hosts.json"

    public let hosts: [KnownHost]
    public let loadedFrom: URL?

    public init(hosts: [KnownHost] = [], loadedFrom: URL? = nil) {
        self.hosts = hosts
        self.loadedFrom = loadedFrom
    }

    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(KnownHostsFile.self, from: data)
        self.init(hosts: file.hosts, loadedFrom: url)
    }

    /// The most specific entry that matches `host`.
    public func lookup(_ host: String) -> KnownHost? {
        hosts
            .filter { HostPattern.matches(pattern: $0.pattern, host: host) }
            .max { HostPattern.specificity($0.pattern) < HostPattern.specificity($1.pattern) }
    }

    public func isTelemetry(_ host: String) -> Bool {
        lookup(host)?.isTelemetry ?? false
    }

    /// Looks for the data file in the places it can live. Returns an empty list if none is found:
    /// the app still works, it just shows no badges.
    public static func loadDefault(appSupport: URL? = nil) -> KnownHosts {
        var candidates: [URL] = []
        if let path = ProcessInfo.processInfo.environment["TATTLE_KNOWN_HOSTS"], !path.isEmpty {
            candidates.append(URL(fileURLWithPath: path))
        }
        // A copy the user edited wins over the bundled one.
        if let appSupport {
            candidates.append(appSupport.appendingPathComponent(fileName))
        }
        if let resources = Bundle.main.resourceURL {
            candidates.append(resources.appendingPathComponent(fileName))
        }
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let dir = executable.deletingLastPathComponent()
            candidates.append(dir.appendingPathComponent(fileName))
            // Inside TattleBar.app: Contents/MacOS/tattle -> Contents/Resources/known-hosts.json
            candidates.append(dir.deletingLastPathComponent().appendingPathComponent("Resources/\(fileName)"))
            // `swift run` from the repo: .build/<triple>/<config>/tattle -> data/known-hosts.json
            var up = dir
            for _ in 0..<4 {
                up = up.deletingLastPathComponent()
                candidates.append(up.appendingPathComponent("data/\(fileName)"))
            }
        }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let loaded = try? KnownHosts(contentsOf: url) { return loaded }
        }
        return KnownHosts()
    }
}
