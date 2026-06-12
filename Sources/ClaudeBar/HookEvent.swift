import Foundation

/// One event forwarded from a Claude Code hook. Claude Code pipes JSON to
/// hook commands on stdin; our hook script relays that JSON to the app's
/// unix socket untouched, so the fields here mirror the official hook input.
/// See: https://docs.anthropic.com/en/docs/claude-code/hooks
struct HookEvent: Decodable {
    let hookEventName: String
    let sessionId: String?
    let transcriptPath: String?
    let cwd: String?
    /// Present on Notification events, e.g.
    /// "Claude needs your permission to use Bash".
    let message: String?
    /// Present on PreToolUse/PostToolUse events.
    let toolName: String?
    /// "plan", "default", "acceptEdits", … (newer Claude Code versions).
    let permissionMode: String?
    /// Injected by claudebar-relay.sh: the terminal device the session
    /// lives on (e.g. "/dev/ttys003"), so answers reach the right pane.
    let claudebarTty: String?

    enum CodingKeys: String, CodingKey {
        case hookEventName = "hook_event_name"
        case sessionId = "session_id"
        case transcriptPath = "transcript_path"
        case cwd
        case message
        case toolName = "tool_name"
        case permissionMode = "permission_mode"
        case claudebarTty = "claudebar_tty"
    }

    var isPermissionRequest: Bool {
        hookEventName == "Notification" &&
            (message?.localizedCaseInsensitiveContains("permission") ?? false)
    }
}
