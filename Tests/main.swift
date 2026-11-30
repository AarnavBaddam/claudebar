// Self-checks for the pure logic. Run with `make check`.
import Foundation

let now = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ ago: TimeInterval) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: now.addingTimeInterval(-ago))
}
func reading(_ json: String) -> Limits.Reading? { Limits.parse(Data(json.utf8), now: now) }

// fresh reading has both windows
assert(LimitsView.color(for: 74) == .systemGreen && LimitsView.color(for: 75) == .systemOrange && LimitsView.color(for: 90) == .systemRed)
assert(reading(#"{"five_hour":13,"seven_day":87.4,"at":"\#(at(60))"}"#) == .init(fiveHour: 13, sevenDay: 87.4))
// a five-hour reading older than five hours has reset
assert(reading(#"{"five_hour":95,"seven_day":40,"at":"\#(at(6 * 3600))"}"#) == .init(fiveHour: nil, sevenDay: 40))
// nulls and garbage
assert(reading(#"{"five_hour":null,"seven_day":null}"#) == .init(fiveHour: nil, sevenDay: nil))
assert(reading("not json") == nil)

assert(Activity.elapsed(5) == "5s")
assert(Activity.elapsed(65) == "1m 05s")
assert(Activity.elapsed(3 * 3600 + 120) == "3h 02m")
// tool calls read as plain phrases
func input(_ json: String) -> HookEvent.ToolInput? { try? JSONDecoder().decode(HookEvent.ToolInput.self, from: Data(json.utf8)) }
assert(Session.describe(tool: "Edit", input: input(#"{"file_path":"/a/b/AppDelegate.swift"}"#)) == "editing AppDelegate.swift")
assert(Session.describe(tool: "Bash", input: input(#"{"command":"npm test","description":"Run tests"}"#)) == "$ Run tests")
assert(Session.describe(tool: "mcp__github__create_pr", input: nil) == "create_pr (github)")
// a field of an unexpected type doesn't sink the rest
assert(input(#"{"url":42,"file_path":"/x/y.txt"}"#)?.filePath == "/x/y.txt")

// overall activity: needs-you > working > done; working names the busiest session
var a = Session(id: "a", started: now); a.cwd = "/p/alpha"
var b = Session(id: "b", started: now); b.cwd = "/p/beta"
assert(Activity.overall([]) == .noSession)
assert(Activity.overall([a, b]) == .ready)
a.lastDone = (now, 30)
assert(Activity.overall([a, b]) == .done(at: now, took: 30))
a.workingSince = now.addingTimeInterval(-65); a.tools = 3; a.action = "reading x"; a.actionAt = now.addingTimeInterval(-1)
b.workingSince = now.addingTimeInterval(-5); b.action = "editing y"; b.actionAt = now
// main bar just says working, timed from the longest turn; the list has the detail
assert(Activity.overall([a, b]).text(now: now) == "working 1m 05s")
assert(b.summary(now: now) == "✳ beta · editing y · 5s")
assert(a.summary(now: now) == "✳ alpha · reading x · 1m 05s · 3⚒")
b.action = String(repeating: "x", count: 50)
assert(b.summary(now: now).contains("xxx… · 5s"))
a.needsYou = true
assert(Activity.overall([a, b]) == .needsYou)
b.action = nil
assert(b.summary(now: now) == "✳ beta · thinking · 5s")

// session scan keeps interactive claude processes on a tty, skips helpers
let ps = """
60264 1 ??       claude bg-pty-host --bg-pty-host /tmp/x
79674 78963 ttys000  claude
62994 62991 ttys001  claude bg-spare --bg-spare /tmp/y
85219 85000 ttys005  /Users/me/.local/bin/claude --dangerously-skip-permissions
90000 1 ttys006  vim claude.md
"""
let found = SessionScanner.parse(ps)
assert(found.map(\.pid) == [79674, 85219])
assert(found.map(\.tty) == ["/dev/ttys000", "/dev/ttys005"])

// the stacked status column
assert(Activity.working(since: now.addingTimeInterval(-65), action: nil, tools: 0).lines(now: now) == ("working", "1m 05s"))
assert(Activity.ready.lines(now: now) == ("ready", nil))

print("all checks passed")
