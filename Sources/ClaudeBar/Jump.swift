import AppKit

/// Takes you to a session: selects its exact tab in Terminal.app or iTerm2
/// (matched by tty over AppleScript), otherwise brings its app forward.
enum Jump {
    static func to(_ session: Session) {
        // The tty normally rides in on hook events. If it's missing or
        // stale, try every `claude` process in the session's directory
        // (background sessions have ttys with no window, so try them all).
        var ttys = [session.tty].compactMap(valid)
        ttys += (session.cwd.map(findTTYs) ?? []).compactMap(valid).filter { !ttys.contains($0) }

        for tty in ttys {
            if session.app != "com.googlecode.iterm2", isRunning("com.apple.Terminal"),
               run(terminalScript(tty)) { return }
            if isRunning("com.googlecode.iterm2"), run(itermScript(tty)) { return }
        }
        // shortcut: other apps (VS Code, Warp, …) only come forward, not to the
        // exact tab; add a case above if your terminal has an AppleScript tty.
        if let app = session.app,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: app).first {
            running.activate()
        } else {
            NSLog("ClaudeBar: no tab found for session \(session.id) (tried \(ttys))")
        }
    }

    /// The tty ends up inside AppleScript source; only a plain pty path may.
    private static func valid(_ tty: String?) -> String? {
        tty.flatMap { $0.range(of: #"^/dev/ttys[0-9]+$"#, options: .regularExpression) != nil ? $0 : nil }
    }

    private static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private static func terminalScript(_ tty: String) -> String {
        """
        tell application "Terminal"
          repeat with w in windows
            repeat with t in tabs of w
              if tty of t is "\(tty)" then
                set selected of t to true
                set index of w to 1
                activate
                return true
              end if
            end repeat
          end repeat
        end tell
        return false
        """
    }

    private static func itermScript(_ tty: String) -> String {
        """
        tell application "iTerm2"
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                if tty of s is "\(tty)" then
                  select w
                  select t
                  select s
                  activate
                  return true
                end if
              end repeat
            end repeat
          end repeat
        end tell
        return false
        """
    }

    /// Runs a script that returns whether it found the tab.
    private static func run(_ source: String) -> Bool {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error = error { NSLog("ClaudeBar: jump failed — \(error)") }
        return result?.booleanValue ?? false
    }

    /// The ttys of every `claude` process running in `cwd`, via ps and lsof.
    private static func findTTYs(cwd: String) -> [String] {
        var found: [String] = []
        for line in output("/bin/ps", ["-axo", "pid=,tty=,comm="]).split(separator: "\n") {
            let f = line.split(separator: " ")
            guard f.count >= 3, f[2].hasSuffix("claude"), f[1] != "??" else { continue }
            let cwds = output("/usr/sbin/lsof", ["-a", "-p", String(f[0]), "-d", "cwd", "-Fn"])
            if cwds.split(separator: "\n").contains(Substring("n" + cwd)) { found.append("/dev/\(f[1])") }
        }
        return found
    }

    private static func output(_ path: String, _ args: [String]) -> String {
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
