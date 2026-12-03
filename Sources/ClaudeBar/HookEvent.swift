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
    /// Added by claudebar-relay.sh: the session's terminal tab and app.
    let tty: String?
    let app: String?
    /// Present on PreToolUse events.
    let toolName: String?
    let toolInput: ToolInput?

    /// The few tool_input fields we use to describe what Claude is doing.
    struct ToolInput: Decodable {
        let command: String?
        let description: String?
        let filePath: String?
        let pattern: String?
        let url: String?
        let query: String?

        enum CodingKeys: String, CodingKey {
            case command, description, pattern, url, query
            case filePath = "file_path"
        }

        // Tools shape their input freely; a field of another type must
        // not drop the whole event.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func field(_ key: CodingKeys) -> String? { (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil }
            command = field(.command)
            description = field(.description)
            filePath = field(.filePath)
            pattern = field(.pattern)
            url = field(.url)
            query = field(.query)
        }
    }

    enum CodingKeys: String, CodingKey {
        case hookEventName = "hook_event_name"
        case sessionId = "session_id"
        case transcriptPath = "transcript_path"
        case cwd
        case message
        case tty = "claudebar_tty"
        case app = "claudebar_app"
        case toolName = "tool_name"
        case toolInput = "tool_input"
    }

    var isPermissionRequest: Bool {
        hookEventName == "Notification" &&
            (message?.localizedCaseInsensitiveContains("permission") ?? false)
    }
}
