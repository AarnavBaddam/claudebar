import Foundation

/// Your plan's rate limits, read from the JSON file a status line script
/// writes (see Config.limitsFile).
enum Limits {
    struct Reading: Equatable {
        let text: String  // "5h 13% · 7d 87%"
        let worst: Double // highest shown percentage, for coloring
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

    /// A reading older than its window has already reset, so it shows "–"
    /// rather than a stale number.
    static func parse(_ json: Data, now: Date = Date()) -> Reading? {
        guard let obj = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else { return nil }
        let age = (obj["at"] as? String).flatMap(iso.date(from:)).map { now.timeIntervalSince($0) } ?? 0

        var shown: [Double] = []
        func part(_ label: String, _ key: String, window: TimeInterval) -> String {
            guard age < window, let pct = obj[key] as? Double else { return "\(label) –" }
            shown.append(pct)
            return "\(label) \(Int(pct.rounded()))%"
        }
        let text = part("5h", "five_hour", window: 5 * 3600) + " · " + part("7d", "seven_day", window: 7 * 86400)
        return Reading(text: text, worst: shown.max() ?? 0)
    }
}
