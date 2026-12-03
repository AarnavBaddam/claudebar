import Foundation

/// Your plan's rate limits, read from the JSON file a status line script
/// writes (see Config.limitsFile).
enum Limits {
    /// Percent used per window; nil when unknown or already reset.
    struct Reading: Equatable {
        let fiveHour: Double?
        let sevenDay: Double?
    }

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func read(path: String, now: Date = Date()) -> Reading? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        return (try? Data(contentsOf: url)).flatMap { parse($0, now: now) }
    }

    /// A reading older than its window has already reset, so it reads nil
    /// rather than a stale number.
    static func parse(_ json: Data, now: Date = Date()) -> Reading? {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let age = (obj["at"] as? String).flatMap(iso.date(from:)).map { now.timeIntervalSince($0) } ?? 0

        func pct(_ key: String, window: TimeInterval) -> Double? {
            age < window ? obj[key] as? Double : nil
        }
        return Reading(fiveHour: pct("five_hour", window: 5 * 3600), sevenDay: pct("seven_day", window: 7 * 86400))
    }
}
