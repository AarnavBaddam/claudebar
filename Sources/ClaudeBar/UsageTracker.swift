import Foundation

/// Live numbers for the sessions that are actually open, with semantics
/// you can verify:
///
///   ctx — current context size of the most recently active session
///         (latest assistant message's full input; compare with /context)
///   out — output tokens generated across all open sessions
///
/// The old version summed input tokens across turns, which re-counts the
/// whole context every turn — a number that looks like usage but isn't.
final class UsageTracker {
    private struct Watch {
        let transcriptPath: String
        var offset: UInt64 = 0
        var contextTokens = 0
        var outputTokens = 0
        var lastActivity = Date.distantPast
    }

    private var watches: [String: Watch] = [:] // session id → watch
    private var timer: Timer?

    var onUpdate: (() -> Void)?

    var summary: String {
        guard !watches.isEmpty else { return "" }
        let current = watches.values.max { $0.lastActivity < $1.lastActivity }
        let out = watches.values.reduce(0) { $0 + $1.outputTokens }
        return "ctx \(Self.compact(current?.contextTokens ?? 0)) · out \(Self.compact(out))"
    }

    func watch(sessionId: String, transcriptPath: String) {
        if watches[sessionId] == nil {
            watches[sessionId] = Watch(transcriptPath: transcriptPath)
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                self?.poll()
            }
        }
        poll()
    }

    func unwatch(sessionId: String) {
        watches.removeValue(forKey: sessionId)
        if watches.isEmpty {
            timer?.invalidate()
            timer = nil
        }
        onUpdate?()
    }

    private func poll() {
        var changed = false
        for (id, watch) in watches {
            var w = watch
            guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: w.transcriptPath)) else {
                continue
            }
            handle.seek(toFileOffset: w.offset)
            let data = handle.readDataToEndOfFile()
            try? handle.close()
            w.offset += UInt64(data.count)
            guard !data.isEmpty else { continue }

            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      obj["type"] as? String == "assistant",
                      let message = obj["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any] else { continue }
                let input = (usage["input_tokens"] as? Int ?? 0)
                    + (usage["cache_read_input_tokens"] as? Int ?? 0)
                    + (usage["cache_creation_input_tokens"] as? Int ?? 0)
                let output = usage["output_tokens"] as? Int ?? 0
                // The latest message's input IS the context right now.
                w.contextTokens = input + output
                w.outputTokens += output
                w.lastActivity = Date()
                changed = true
            }
            watches[id] = w
        }
        if changed {
            onUpdate?()
        }
    }

    private static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fk", Double(n) / 1_000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}
