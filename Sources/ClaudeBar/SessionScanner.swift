import AppKit

/// Finds every open Claude Code session by looking at running processes,
/// so sessions that have sat idle since ClaudeBar started still show up.
/// Hook events only tell us about sessions that do something.
enum SessionScanner {
    struct Found: Equatable {
        let pid: Int32
        let tty: String
        var cwd: String?
        var app: String?
    }

    /// Interactive `claude` processes from `ps -axo pid=,ppid=,tty=,args=`
    /// output: on a real tty, and not one of Claude's own background
    /// helpers (`claude bg-pty-host`, `claude bg-spare`, …).
    static func parse(_ ps: String) -> [(pid: Int32, ppid: Int32, tty: String)] {
        ps.split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count >= 4, let pid = Int32(f[0]), let ppid = Int32(f[1]), f[2] != "??",
                  f[3].split(separator: "/").last == "claude" else { return nil }
            if f.count == 5, f[4].hasPrefix("bg-") { return nil }
            return (pid, ppid, "/dev/\(f[2])")
        }
    }

    /// Slow-ish (one lsof per session), so call it off the main thread.
    static func scan() -> [Found] {
        let ps = run("/bin/ps", ["-axo", "pid=,ppid=,tty=,args="])
        var parents: [Int32: Int32] = [:]
        for line in ps.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if f.count >= 2, let pid = Int32(f[0]), let ppid = Int32(f[1]) { parents[pid] = ppid }
        }
        return parse(ps).map { p in
            let cwd = run("/usr/sbin/lsof", ["-a", "-p", "\(p.pid)", "-d", "cwd", "-Fn"])
                .split(separator: "\n").first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
            return Found(pid: p.pid, tty: p.tty, cwd: cwd, app: hostApp(of: p.ppid, parents: parents))
        }
    }

    /// The app a process runs under: the first ancestor that's an app.
    private static func hostApp(of pid: Int32, parents: [Int32: Int32]) -> String? {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier { return id }
            guard let next = parents[pid] else { return nil }
            pid = next
        }
        return nil
    }

    private static func run(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
