import AppKit

/// Takes you to a session: selects its exact tab in Terminal.app or iTerm2
/// (matched by tty over AppleScript), otherwise brings its app forward.
enum Jump {
    static func to(_ session: Session) {
        // The tty arrives over our socket; only a plain pty path gets near
        // an AppleScript source string.
        let tty = session.tty.flatMap { $0.range(of: #"^/dev/ttys[0-9]+$"#, options: .regularExpression) != nil ? $0 : nil }

        if let tty = tty {
            switch session.app {
            case "com.apple.Terminal":
                return run("""
                tell application "Terminal"
                  repeat with w in windows
                    repeat with t in tabs of w
                      if tty of t is "\(tty)" then
                        set selected of t to true
                        set index of w to 1
                      end if
                    end repeat
                  end repeat
                  activate
                end tell
                """)
            case "com.googlecode.iterm2":
                return run("""
                tell application "iTerm2"
                  repeat with w in windows
                    repeat with t in tabs of w
                      repeat with s in sessions of t
                        if tty of s is "\(tty)" then
                          select w
                          select t
                          select s
                        end if
                      end repeat
                    end repeat
                  end repeat
                  activate
                end tell
                """)
            default:
                break
            }
        }
        // shortcut: other apps (VS Code, Warp, …) only come forward, not to the
        // exact tab; add a case above if your terminal has an AppleScript tty.
        if let app = session.app,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: app).first {
            running.activate()
        }
    }

    private static func run(_ source: String) {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error = error { NSLog("ClaudeBar: jump failed — \(error)") }
    }
}
