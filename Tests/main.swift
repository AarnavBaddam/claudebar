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

// one session done, another still working: the bar says working
var c = Session(id: "c", started: now); c.lastDone = (now, 10)
var d = Session(id: "d", started: now); d.workingSince = now.addingTimeInterval(-5)
assert(Activity.overall([c, d]).text(now: now) == "working 5s")

// the session list comes from Claude Code's registry files
func entry(_ json: String) -> SessionScanner.Found? { SessionScanner.parse(Data(json.utf8)) }
let reg = entry(#"{"pid":66887,"sessionId":"s1","cwd":"/p/alpha","startedAt":1800000000000,"kind":"interactive","name":"alpha-ad","nameSource":"derived","status":"busy","statusUpdatedAt":1800000005000}"#)
assert(reg?.pid == 66887 && reg?.sessionId == "s1" && reg?.status == "busy")
assert(reg?.title == nil) // derived names fall back to the folder
assert(reg?.statusAt == now.addingTimeInterval(5))
assert(entry(#"{"pid":1,"sessionId":"s2","startedAt":1,"kind":"interactive","name":"Night run","nameSource":"auto"}"#)?.title == "Night run")
assert(entry(#"{"pid":4,"sessionId":"s4","startedAt":1,"kind":"bg"}"#) == nil) // background sessions aren't listed
assert(entry(#"{"pid":2,"sessionId":"s3","startedAt":1,"kind":"daemon"}"#) == nil)
assert(entry(#"{"pid":3}"#) == nil)
assert(entry("not json") == nil)

// the registry corrects hook state only when it changed after the last hook
var e = Session(id: "e", started: now)
e.reconcile(status: "busy", at: now) // a turn that started before ClaudeBar
assert(e.activity == .working(since: now, action: nil, tools: 0))
e.hookAt = now.addingTimeInterval(10)
e.reconcile(status: "idle", at: now.addingTimeInterval(5)) // stale: the hook is newer
assert(e.workingSince == now)
e.reconcile(status: "idle", at: now.addingTimeInterval(20)) // a missed Stop
assert(e.activity == .done(at: now.addingTimeInterval(20), took: 20))
e.reconcile(status: "waiting", at: now.addingTimeInterval(30))
assert(e.activity == .needsYou)
e.reconcile(status: "busy", at: now.addingTimeInterval(40))
assert(!e.needsYou && e.workingSince == now.addingTimeInterval(40))

// the stacked status column
assert(Activity.working(since: now.addingTimeInterval(-65), action: nil, tools: 0).lines(now: now) == ("working", "1m 05s"))
assert(Activity.ready.lines(now: now) == ("ready", nil))

print("all checks passed")
