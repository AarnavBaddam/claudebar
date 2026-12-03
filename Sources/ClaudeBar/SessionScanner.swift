import AppKit
import Darwin

/// Lists every open Claude Code session from Claude Code's own registry,
/// ~/.claude/sessions/<pid>.json: one file per live session, carrying its
/// real session id and whether it's busy, waiting on you, or idle. Hook
/// events can be missed or come from throwaway runs; this can't.
enum SessionScanner {
    struct Found: Equatable {
        let pid: Int32
        let sessionId: String
        var cwd: String?
        /// A name you or Claude gave the session; nil for derived ones.
        var title: String?
        let started: Date
        /// "busy", "waiting" (needs you), "idle" or "shell".
        var status: String?
        var statusAt: Date?
        var tty: String?
        var app: String?
    }

    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/sessions")

    /// One registry file. Only sessions you opened in a terminal count:
    /// background ("bg") sessions and daemon processes register too.
    static func parse(_ data: Data) -> Found? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (json["pid"] as? NSNumber)?.int32Value,
              let id = json["sessionId"] as? String,
              let startedMs = json["startedAt"] as? Double else { return nil }
        if let kind = json["kind"] as? String, kind != "interactive" { return nil }
        let given = (json["nameSource"] as? String).map { $0 != "derived" } ?? false
        return Found(pid: pid, sessionId: id, cwd: json["cwd"] as? String,
                     title: given ? json["name"] as? String : nil,
                     started: Date(timeIntervalSince1970: startedMs / 1000),
                     status: json["status"] as? String,
                     statusAt: (json["statusUpdatedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) })
    }

    /// Cheap (a few small files and syscalls, no subprocesses), but it
    /// touches NSRunningApplication, so keep it off the main thread anyway.
    static func scan() -> [Found] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard var found = (try? Data(contentsOf: url)).flatMap(parse),
                  let info = bsdInfo(found.pid),
                  // A crashed session leaves its file behind, and its pid can be
                  // reused: the live process must predate the registration.
                  TimeInterval(info.pbi_start_tvsec) <= found.started.timeIntervalSince1970 + 2
            else { return nil }
            found.tty = tty(info)
            found.app = hostApp(of: Int32(info.pbi_ppid))
            return found
        }
    }

    private static func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? info : nil
    }

    /// The process's terminal, e.g. /dev/ttys003, or nil if it has none.
    private static func tty(_ info: proc_bsdinfo) -> String? {
        guard info.e_tdev != UInt32.max, let name = devname(dev_t(bitPattern: info.e_tdev), S_IFCHR)
        else { return nil }
        return "/dev/" + String(cString: name)
    }

    /// The app a process runs under: the first ancestor that's an app.
    private static func hostApp(of pid: Int32) -> String? {
        var pid = pid
        for _ in 0..<12 where pid > 1 {
            if let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier { return id }
            guard let info = bsdInfo(pid) else { return nil }
            pid = Int32(info.pbi_ppid)
        }
        return nil
    }
}
