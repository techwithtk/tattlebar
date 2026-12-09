import Foundation

/// Host patterns used by block rules and by the known-hosts list.
/// - `api.example.com` matches that host only.
/// - `*.example.com` matches any subdomain of example.com, not example.com itself.
public enum HostPattern {
    public static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while text.hasSuffix(".") { text.removeLast() }
        return text
    }

    public static func matches(pattern rawPattern: String, host rawHost: String) -> Bool {
        let pattern = normalize(rawPattern)
        let host = normalize(rawHost)
        guard !pattern.isEmpty, !host.isEmpty else { return false }
        if pattern.hasPrefix("*.") {
            let suffix = String(pattern.dropFirst(1))  // ".example.com"
            return host.hasSuffix(suffix) && host.count > suffix.count
        }
        return pattern == host
    }

    /// Higher is more specific. An exact match beats any wildcard; a longer wildcard beats a shorter one.
    public static func specificity(_ rawPattern: String) -> Int {
        let pattern = normalize(rawPattern)
        return pattern.hasPrefix("*.") ? pattern.count : 10_000 + pattern.count
    }
}

/// The list of hosts the proxy refuses. Empty by default: nothing is blocked until the user says so.
public final class BlockRules: @unchecked Sendable {
    private let lock = NSLock()
    private var patterns: Set<String>
    private let storage: Storage?

    /// Called after every change, with the new list.
    public var onChange: (([String]) -> Void)?

    public init(hosts: [String] = [], storage: Storage? = nil) {
        self.storage = storage
        var initial = Set(hosts.map(HostPattern.normalize).filter { !$0.isEmpty })
        if let storage {
            initial.formUnion(storage.loadBlockedHosts().map(HostPattern.normalize).filter { !$0.isEmpty })
        }
        patterns = initial
    }

    public var hosts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return patterns.sorted()
    }

    public func isBlocked(_ host: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return patterns.contains { HostPattern.matches(pattern: $0, host: host) }
    }

    public func block(_ host: String) {
        change { $0.insert(HostPattern.normalize(host)) }
    }

    public func unblock(_ host: String) {
        change { $0.remove(HostPattern.normalize(host)) }
    }

    private func change(_ body: (inout Set<String>) -> Void) {
        lock.lock()
        let before = patterns
        body(&patterns)
        patterns.remove("")
        let after = patterns
        lock.unlock()
        guard before != after else { return }
        let sorted = after.sorted()
        try? storage?.saveBlockedHosts(sorted)
        onChange?(sorted)
    }
}
