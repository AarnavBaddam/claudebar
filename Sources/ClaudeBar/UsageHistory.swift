import Foundation

/// Scans every Claude Code transcript under ~/.claude/projects and keeps
/// hourly token buckets, so the Touch Bar can draw the 5-hour and weekly
/// usage bars.
///
/// Accuracy notes:
///  - The 5-hour window is a *block*, the way Claude's limits work: it
///    starts at your first message (floored to the hour) and ends 5 hours
///    later — not "the last 5 clock hours". The snapshot includes how long
///    until the block resets.
///  - Buckets and per-file read offsets persist in
///    ~/.claudebar/usage-cache.json, so a restart doesn't re-read a week
///    of transcripts and unchanged files are never reopened.
///  - Cache *reads* are excluded from counting (they're nearly free and
///    would swamp the bars). Budgets live in config — Anthropic doesn't
///    publish the real limit math, so tune them against /usage.
final class UsageHistory {
    struct Snapshot {
        let fiveHourFraction: Double
        /// Seconds until the current 5h block resets; nil when idle.
        let fiveHourRemaining: TimeInterval?
        let weeklyFraction: Double
    }

    var onUpdate: ((Snapshot) -> Void)?

    private let config: Config
    private let queue = DispatchQueue(label: "claudebar.usage-history", qos: .utility)
    private var timer: Timer?

    /// Tokens per hour, keyed by hours-since-epoch.
    private var hourBuckets: [Int: Int] = [:]
    /// How far we've read each transcript, plus its mtime at that point —
    /// files that haven't changed are skipped without being opened.
    private var fileOffsets: [String: FileMark] = [:]

    private struct FileMark: Codable {
        var offset: UInt64
        var mtime: TimeInterval
    }

    private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    init(config: Config) {
        self.config = config
        loadCache()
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

    private var cacheURL: URL {
        Config.directory.appendingPathComponent("usage-cache.json")
    }

    // MARK: - Scanning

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
            // Unchanged since last time? Don't even open it.
            if let mark = fileOffsets[url.path],
               mark.mtime >= mtime.timeIntervalSince1970 { continue }
            ingest(url, mtime: mtime)
        }

        // Drop buckets that have aged out of the weekly window, and marks
        // for files that no longer exist.
        let oldestHour = Int(Date().addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970) / 3600
        hourBuckets = hourBuckets.filter { $0.key >= oldestHour }
        fileOffsets = fileOffsets.filter { fm.fileExists(atPath: $0.key) }

        saveCache()
        let snapshot = makeSnapshot()
        DispatchQueue.main.async { self.onUpdate?(snapshot) }
    }

    private func ingest(_ url: URL, mtime: Date) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let offset = fileOffsets[url.path]?.offset ?? 0
        handle.seek(toFileOffset: offset)
        let data = handle.readDataToEndOfFile()
        fileOffsets[url.path] = FileMark(offset: offset + UInt64(data.count),
                                         mtime: mtime.timeIntervalSince1970)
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

    // MARK: - Snapshot

    private func makeSnapshot() -> Snapshot {
        let now = Date()
        let nowHour = Int(now.timeIntervalSince1970) / 3600

        // Chain 5h blocks through the activity history: a block starts at
        // the first active hour, runs 5 hours, and the next activity after
        // it ends starts a fresh one.
        var blockStart: Int?
        for hour in hourBuckets.keys.sorted() {
            if let start = blockStart, hour < start + 5 { continue }
            blockStart = hour
        }

        var fiveHourTokens = 0
        var remaining: TimeInterval?
        if let start = blockStart, nowHour < start + 5 {
            fiveHourTokens = hourBuckets
                .filter { $0.key >= start && $0.key < start + 5 }
                .values.reduce(0, +)
            remaining = TimeInterval((start + 5) * 3600) - now.timeIntervalSince1970
        }

        let weeklyTokens = hourBuckets.values.reduce(0, +)

        return Snapshot(
            fiveHourFraction: min(1, Double(fiveHourTokens) / Double(max(1, config.fiveHourTokenBudget))),
            fiveHourRemaining: remaining,
            weeklyFraction: min(1, Double(weeklyTokens) / Double(max(1, config.weeklyTokenBudget)))
        )
    }

    // MARK: - Cache

    private struct Cache: Codable {
        var buckets: [Int: Int]
        var offsets: [String: FileMark]
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        hourBuckets = cache.buckets
        fileOffsets = cache.offsets
    }

    private func saveCache() {
        let cache = Cache(buckets: hourBuckets, offsets: fileOffsets)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
