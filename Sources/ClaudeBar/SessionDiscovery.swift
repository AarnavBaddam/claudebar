import Foundation

/// Finds Claude Code sessions that were already running when ClaudeBar
/// launched — their SessionStart hooks fired before we were around to
/// hear them, so without this the bar stays asleep until a new session
/// starts.
///
/// Interactive sessions are `claude` processes with a controlling
/// terminal (subagents and helpers run detached). Each one is paired
/// with the freshest transcript for its working directory; if several
/// sessions share a directory the tty pairing is a guess, but the next
/// hook event from each session corrects it.
enum SessionDiscovery {
    struct Found {
        let sessionId: String
        let transcriptPath: String
        let cwd: String
        let tty: String?
    }

    static func discover() -> [Found] {
        var ttysByCwd: [String: [String]] = [:]
        for process in interactiveClaudeProcesses() {
            guard let cwd = workingDirectory(ofPid: process.pid) else { continue }
            ttysByCwd[cwd, default: []].append(process.tty)
        }

        let fm = FileManager.default
        let projects = fm.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects", isDirectory: true)

        var results: [Found] = []
        for (cwd, ttys) in ttysByCwd {
            let dir = projects.appendingPathComponent(projectDirectoryName(for: cwd))
            guard let files = try? fm.contentsOfDirectory(at: dir,
                                                          includingPropertiesForKeys: [.contentModificationDateKey]) else {
                continue
            }
            let newest = files
                .filter { $0.pathExtension == "jsonl" }
                .sorted { mtime($0) > mtime($1) }
                .prefix(ttys.count)
            for (index, url) in newest.enumerated() {
                results.append(Found(sessionId: url.deletingPathExtension().lastPathComponent,
                                     transcriptPath: url.path,
                                     cwd: cwd,
                                     tty: index < ttys.count ? ttys[index] : nil))
            }
        }
        return results
    }

    /// The ttys that currently host an interactive claude process — used
    /// to prune sessions whose terminal has gone away without us hearing
    /// a SessionEnd.
    static func liveTTYs() -> Set<String> {
        Set(interactiveClaudeProcesses().map { $0.tty })
    }

    // MARK: - Process inspection

    private static func interactiveClaudeProcesses() -> [(pid: Int32, tty: String)] {
        guard let output = run("/bin/ps", ["ax", "-o", "pid=,tty=,comm="]) else { return [] }
        var found: [(Int32, String)] = []
        for line in output.split(separator: "\n") {
            let columns = line.split(separator: " ", omittingEmptySubsequences: true)
            guard columns.count >= 3,
                  let pid = Int32(columns[0]),
                  columns[1].hasPrefix("tty") else { continue }
            let command = columns[2...].joined(separator: " ")
            guard command == "claude" || command.hasSuffix("/claude") else { continue }
            found.append((pid, "/dev/" + columns[1]))
        }
        return found
    }

    private static func workingDirectory(ofPid pid: Int32) -> String? {
        guard let output = run("/usr/sbin/lsof", ["-a", "-p", "\(pid)", "-d", "cwd", "-Fn"]) else {
            return nil
        }
        for line in output.split(separator: "\n") where line.hasPrefix("n") {
            return String(line.dropFirst())
        }
        return nil
    }

    /// Claude Code names project directories by flattening the cwd:
    /// "/Users/z/my.proj" → "-Users-z-my-proj".
    private static func projectDirectoryName(for cwd: String) -> String {
        String(cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    private static func mtime(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    private static func run(_ path: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe()
        do { try process.run() } catch { return nil }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
