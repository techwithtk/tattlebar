import Foundation

public enum Format {
    /// Decimal units, like Finder: 1 KB = 1000 bytes.
    public static func bytes(_ count: Int) -> String {
        let value = Double(max(0, count))
        if value < 1000 { return "\(Int(value)) B" }
        let units = ["KB", "MB", "GB", "TB"]
        var scaled = value / 1000
        var unit = 0
        while scaled >= 999.95 && unit < units.count - 1 {
            scaled /= 1000
            unit += 1
        }
        let text = scaled >= 100 ? String(format: "%.0f", scaled) : String(format: "%.1f", scaled)
        return "\(text) \(units[unit])"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 1 { return "under 1 s" }
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 {
            let rest = total % 60
            return minutes < 10 && rest > 0 ? "\(minutes) min \(rest) s" : "\(minutes) min"
        }
        let hours = minutes / 60
        let restMinutes = minutes % 60
        return restMinutes > 0 ? "\(hours) h \(restMinutes) min" : "\(hours) h"
    }

    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 3 { return "now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86_400)d ago"
    }

    public static func count(_ number: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(number) \(number == 1 ? singular : (plural ?? singular + "s"))"
    }

    public static func dateTime(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss zzz"
        return formatter.string(from: date)
    }
}
