import Foundation

/// Everything TattleBar writes lives in one folder:
/// `~/Library/Application Support/TattleBar/` (or `$TATTLE_HOME`).
///
/// - `connections.jsonl`: one finished connection per line. Plain text you can read.
/// - `blocked-hosts.json`: the hosts you chose to block.
/// - `runtime.json`: port and control token of the running proxy. Removed on quit.
/// - `listeners.json`: the per-session ports in use, so they come back if the app restarts.
/// - `receipts/`: receipts you exported.
public final class Storage: @unchecked Sendable {
    public let directory: URL
    private let queue = DispatchQueue(label: "dev.tattlebar.storage")

    public var connectionsURL: URL { directory.appendingPathComponent("connections.jsonl") }
    public var blockedURL: URL { directory.appendingPathComponent("blocked-hosts.json") }
    public var runtimeURL: URL { directory.appendingPathComponent("runtime.json") }
    public var listenersURL: URL { directory.appendingPathComponent("listeners.json") }
    public var receiptsURL: URL { directory.appendingPathComponent("receipts", isDirectory: true) }

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    public static func defaultDirectory() -> URL {
        if let home = ProcessInfo.processInfo.environment["TATTLE_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(Tattle.appName, isDirectory: true)
    }

    // MARK: JSON

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Storage.timestamp(date))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = Storage.date(fromTimestamp: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "bad date \(text)")
            }
            return date
        }
        return decoder
    }

    /// ISO 8601 in UTC with milliseconds, for example `2026-12-08T20:41:07.512Z`.
    public static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    public static func date(fromTimestamp text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    // MARK: Connections

    /// Appends one finished connection. Returns at once; the write happens on a background queue.
    public func append(_ record: ConnectionRecord) {
        queue.async { [self] in
            guard var line = try? Storage.makeEncoder().encode(record) else { return }
            line.append(0x0A)
            let path = connectionsURL.path
            if !FileManager.default.fileExists(atPath: path) {
                FileManager.default.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: connectionsURL) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }
    }

    /// Waits until every queued write is on disk.
    public func flush() {
        queue.sync {}
    }

    public func loadRecords() -> [ConnectionRecord] {
        flush()
        guard let data = try? Data(contentsOf: connectionsURL) else { return [] }
        let decoder = Storage.makeDecoder()
        var records: [ConnectionRecord] = []
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            // A torn last line (crash mid-write) is skipped, not fatal.
            if let record = try? decoder.decode(ConnectionRecord.self, from: Data(line)) {
                records.append(record)
            }
        }
        return records
    }

    public func clearRecords() {
        queue.sync {
            try? FileManager.default.removeItem(at: connectionsURL)
        }
    }

    // MARK: Block rules

    public func saveBlockedHosts(_ hosts: [String]) throws {
        let data = try JSONEncoder().encode(hosts.sorted())
        try write(data, to: blockedURL)
    }

    public func loadBlockedHosts() -> [String] {
        guard let data = try? Data(contentsOf: blockedURL),
              let hosts = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return hosts
    }

    // MARK: Session listeners

    public func saveListeners(_ listeners: [SessionListener]) {
        guard let data = try? Storage.makeEncoder().encode(listeners) else { return }
        try? write(data, to: listenersURL)
    }

    public func loadListeners() -> [SessionListener] {
        guard let data = try? Data(contentsOf: listenersURL),
              let listeners = try? Storage.makeDecoder().decode([SessionListener].self, from: data) else { return [] }
        return listeners
    }

    // MARK: Runtime info

    public func writeRuntime(_ info: RuntimeInfo) throws {
        try write(try Storage.makeEncoder().encode(info), to: runtimeURL)
    }

    public func readRuntime() -> RuntimeInfo? {
        guard let data = try? Data(contentsOf: runtimeURL) else { return nil }
        return try? Storage.makeDecoder().decode(RuntimeInfo.self, from: data)
    }

    public func clearRuntime() {
        try? FileManager.default.removeItem(at: runtimeURL)
    }

    private func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func makeToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}
