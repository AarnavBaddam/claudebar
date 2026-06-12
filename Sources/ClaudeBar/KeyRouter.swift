import AppKit

/// Gets an answer to the pane that asked for it. With several Claude
/// sessions split across one window, blindly typing into the focused pane
/// answers the wrong question — so we route by the session's tty:
///
///   1. tmux pane with that tty?  → tmux send-keys (no focus change needed)
///   2. iTerm2 / Terminal split?  → select the right pane first, then type
///   3. otherwise                 → type into the frontmost app as before
enum KeyRouter {
    enum Key {
        case text(String)
        case escape
        case enter
    }

    static func send(_ key: Key, toTTY tty: String?) {
        if let tty = tty, sendViaTmux(key, tty: tty) { return }
        if let tty = tty { focusPane(withTTY: tty) }
        sendToFrontmost(key)
    }

    static func sendToFrontmost(_ key: Key) {
        switch key {
        case .text(let s): KeySender.type(s)
        case .escape: KeySender.tap(KeySender.escape)
        case .enter: KeySender.tap(KeySender.returnKey)
        }
    }

    // MARK: - tmux

    private static let tmuxPath: String? =
        ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }

    private static func sendViaTmux(_ key: Key, tty: String) -> Bool {
        guard let tmux = tmuxPath, let pane = tmuxPane(forTTY: tty, tmux: tmux) else {
            return false
        }
        var args = ["send-keys", "-t", pane]
        switch key {
        case .text(let s): args += ["-l", s]
        case .escape: args.append("Escape")
        case .enter: args.append("Enter")
        }
        return run(tmux, args).ok
    }

    private static func tmuxPane(forTTY tty: String, tmux: String) -> String? {
        let result = run(tmux, ["list-panes", "-a", "-F", "#{pane_tty} #{pane_id}"])
        guard result.ok else { return nil }
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, parts[0] == Substring(tty) {
                return String(parts[1])
            }
        }
        return nil
    }

    // MARK: - iTerm2 / Terminal pane selection

    /// Select the split pane that owns the tty, so the keystrokes we're
    /// about to send land in it. Needs the one-time Automation permission
    /// ("ClaudeBar wants to control iTerm2/Terminal"); if the user declined
    /// it we quietly fall back to the focused pane.
    private static func focusPane(withTTY tty: String) {
        guard let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
            return
        }
        let script: String
        switch frontmost {
        case "com.googlecode.iterm2":
            script = """
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with s in sessions of t
                    if tty of s is "\(tty)" then
                      select s
                      return
                    end if
                  end repeat
                end repeat
              end repeat
            end tell
            """
        case "com.apple.Terminal":
            script = """
            tell application "Terminal"
              repeat with w in windows
                repeat with t in tabs of w
                  if tty of t is "\(tty)" then
                    set selected of t to true
                    return
                  end if
                end repeat
              end repeat
            end tell
            """
        default:
            return
        }
        _ = run("/usr/bin/osascript", ["-e", script])
    }

    private static func run(_ path: String, _ args: [String]) -> (ok: Bool, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe()
        do { try process.run() } catch { return (false, "") }
        process.waitUntilExit()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        return (process.terminationStatus == 0, String(data: data, encoding: .utf8) ?? "")
    }
}
