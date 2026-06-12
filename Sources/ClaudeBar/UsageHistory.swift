import Foundation

/// Scans every Claude Code transcript under ~/.claude/projects and keeps
/// hourly token buckets, so the Touch Bar can draw "how much of my 5-hour
/// and weekly window have I burned" bars.
///
/// Heuristic, not gospel: Anthropic doesn't publish how rate limits are
/// computed, so we count input + output + cache-creation tokens (cache
/// *reads* are excluded — they're nearly free and would swamp the bars)
/// against budgets you can tune in config.json.
final class UsageHistory {
    struct Snapshot {
        let fiveHourFraction: Double
        let weeklyFraction: Double
    }

    var onUpdate: ((Snapshot) -> Void)?

    private let config: Config
    private let queue = DispatchQueue(label: "claudebar.usage-history", qos: .utility)
    private var timer: Timer?

    /// Tokens per hour, keyed by hours-since-epoch.
    private var hourBuckets: [Int: Int] = [:]
    /// How far we've read each transcript, so rescans are incremental.
    private var fileOffsets: [String: UInt64] = [:]

    private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    init(config: Config) {
        self.config = config
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.queue.async { self?.scan() }
        }
        queue.async { self.scan() }
    }

    private var projectsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    private func scan() {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: projectsDirectory,
                                             includingPropertiesForKeys: [.contentModificationDateKey],
                                             options: [.skipsHiddenFiles]) else { return }

        // Anything not touched in over a week can't move the bars.
        let cutoff = Date().addingTimeInterval(-8 * 24 * 3600)
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            guard mtime > cutoff else { continue }
            ingest(url)
        }

        // Drop buckets that have aged out of the weekly window.
        let oldestHour = Int(Date().addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970) / 3600
        hourBuckets = hourBuckets.filter { $0.key >= oldestHour }

        let snapshot = makeSnapshot()
        DispatchQueue.main.async { self.onUpdate?(snapshot) }
    }

    private func ingest(_ url: URL) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let key = url.path
        let offset = fileOffsets[key] ?? 0
        handle.seek(toFileOffset: offset)
        let data = handle.readDataToEndOfFile()
        fileOffsets[key] = offset + UInt64(data.count)
        guard !data.isEmpty else { return }

        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  obj["type"] as? String == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any],
                  let timestamp = obj["timestamp"] as? String,
                  let date = Self.isoWithFraction.date(from: timestamp)
                      ?? Self.isoPlain.date(from: timestamp)
            else { continue }

            let tokens = (usage["input_tokens"] as? Int ?? 0)
                + (usage["output_tokens"] as? Int ?? 0)
                + (usage["cache_creation_input_tokens"] as? Int ?? 0)
            let hour = Int(date.timeIntervalSince1970) / 3600
            hourBuckets[hour, default: 0] += tokens
        }
    }

    private func makeSnapshot() -> Snapshot {
        let nowHour = Int(Date().timeIntervalSince1970) / 3600
        var fiveHour = 0
        var weekly = 0
        for (hour, tokens) in hourBuckets {
            if hour > nowHour - 5 { fiveHour += tokens }
            if hour > nowHour - 7 * 24 { weekly += tokens }
        }
        return Snapshot(
            fiveHourFraction: min(1, Double(fiveHour) / Double(max(1, config.fiveHourTokenBudget))),
            weeklyFraction: min(1, Double(weekly) / Double(max(1, config.weeklyTokenBudget)))
        )
    }
}
