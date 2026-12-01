import Foundation

/// One live Claude Code session, as seen through its hook events.
struct Session {
    let id: String
    var started: Date
    var cwd: String?
    /// Terminal tab and app running it (tagged by claudebar-relay.sh).
    var tty: String?
    var app: String?
    /// Set from your prompt until Claude stops.
    var workingSince: Date?
    /// What Claude is doing right now, e.g. "editing AppDelegate.swift".
    var action: String?
    var actionAt: Date?
    var tools = 0
    var lastDone: (at: Date, took: TimeInterval?)?
    var needsYou = false
    /// A name you or Claude gave the session, from Claude Code's registry.
    var title: String?
    /// When the last hook event for this session arrived.
    var hookAt: Date?

    init(id: String, started: Date = Date()) {
        self.id = id
        self.started = started
    }

    var name: String {
        title ?? cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "session"
    }

    /// Applies Claude Code's own status for the session ("busy", "waiting",
    /// "idle", "shell"). Hooks carry the detail and usually arrive first, so
    /// the registry only wins when it changed after the last hook event: that
    /// fixes a missed Stop, a turn that started before ClaudeBar, a crash.
    mutating func reconcile(status: String?, at: Date?) {
        guard let status = status, let at = at, hookAt.map({ at > $0 }) ?? true else { return }
        switch status {
        case "busy":
            needsYou = false
            if workingSince == nil { workingSince = at }
        case "waiting":
            needsYou = true
        default:
            needsYou = false
            if let since = workingSince {
                lastDone = (at, at.timeIntervalSince(since))
                workingSince = nil
                action = nil
            }
        }
    }

    /// One line for the session list: "✳ claudebar · editing AppDelegate.swift".
    func summary(now: Date = Date()) -> String {
        switch activity {
        case let .working(since, action, tools):
            let detail = action ?? "thinking"
            let clipped = detail.count > 34 ? detail.prefix(33) + "…" : Substring(detail)
            return "✳ \(name) · \(clipped) · \(Activity.elapsed(now.timeIntervalSince(since)))" +
                (tools > 0 ? " · \(tools)⚒" : "")
        case .needsYou: return "! \(name) · needs you"
        case let .done(at, _):
            return "✓ \(name) · done \(DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short))"
        case .ready, .noSession: return "· \(name)"
        }
    }

    var activity: Activity {
        if needsYou { return .needsYou }
        if let since = workingSince { return .working(since: since, action: action, tools: tools) }
        if let done = lastDone { return .done(at: done.at, took: done.took) }
        return .ready
    }

    /// A short phrase for a tool call, from PreToolUse's tool_name and tool_input.
    static func describe(tool: String, input: HookEvent.ToolInput?) -> String {
        let file = input?.filePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "a file"
        switch tool {
        case "Bash": return "$ " + (input?.description ?? input?.command ?? "shell")
        case "Edit", "MultiEdit", "NotebookEdit": return "editing \(file)"
        case "Write": return "writing \(file)"
        case "Read": return "reading \(file)"
        case "Grep", "Glob": return "searching \(input?.pattern ?? "files")"
        case "WebFetch": return "fetching \(input?.url.flatMap { URL(string: $0)?.host } ?? "a page")"
        case "WebSearch": return "web: \(input?.query ?? "search")"
        case "Task", "Agent": return "agent: \(input?.description ?? "subagent")"
        case "TodoWrite": return "planning"
        default:
            // mcp__server__tool reads better as "tool (server)".
            let parts = tool.components(separatedBy: "__")
            if parts.count == 3, parts[0] == "mcp" { return "\(parts[2]) (\(parts[1]))" }
            return tool
        }
    }
}

/// What Claude is up to, across all live sessions.
enum Activity: Equatable {
    case noSession
    case ready
    case needsYou
    case working(since: Date, action: String?, tools: Int)
    case done(at: Date, took: TimeInterval?)

    /// Needs-you beats working beats done. Working counts from the
    /// longest-running turn; per-session detail lives in the session list.
    static func overall(_ sessions: [Session]) -> Activity {
        if sessions.isEmpty { return .noSession }
        if sessions.contains(where: { $0.needsYou }) { return .needsYou }
        if let since = sessions.compactMap({ $0.workingSince }).min() {
            return .working(since: since, action: nil, tools: 0)
        }
        if let done = sessions.compactMap({ $0.lastDone }).max(by: { $0.at < $1.at }) {
            return .done(at: done.at, took: done.took)
        }
        return .ready
    }

    var mood: PetView.Mood {
        switch self {
        case .noSession, .ready: return .idle
        case .working: return .working
        case .needsYou: return .needsYou
        case .done: return .done
        }
    }

    /// The status stacked in two short lines, like the limits beside it.
    func lines(now: Date = Date()) -> (top: String, bottom: String?) {
        switch self {
        case .noSession: return ("no", "session")
        case .ready: return ("ready", nil)
        case .needsYou: return ("needs", "you")
        case let .working(since, _, _): return ("working", Self.elapsed(now.timeIntervalSince(since)))
        case let .done(at, _):
            return ("✓ done", DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short))
        }
    }

    func text(now: Date = Date()) -> String {
        switch self {
        case .noSession: return "no session"
        case .ready: return "ready"
        case .needsYou: return "needs you"
        case let .working(since, _, _):
            return "working \(Self.elapsed(now.timeIntervalSince(since)))"
        case let .done(at, _):
            return "✓ done \(DateFormatter.localizedString(from: at, dateStyle: .none, timeStyle: .short))"
        }
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(String(format: "%02d", s % 60))s" }
        return "\(s / 3600)h \(String(format: "%02d", s / 60 % 60))m"
    }
}
