// Self-checks for the pure logic. Run with `make check`.
import Foundation

let now = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ ago: TimeInterval) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: now.addingTimeInterval(-ago))
}
func reading(_ json: String) -> Limits.Reading? { Limits.parse(Data(json.utf8), now: now) }

// fresh reading shows both windows; worst drives the color
assert(reading(#"{"five_hour":13,"seven_day":87.4,"at":"\#(at(60))"}"#) == .init(text: "5h 13% · 7d 87%", worst: 87.4))
// a five-hour reading older than five hours has reset
assert(reading(#"{"five_hour":95,"seven_day":40,"at":"\#(at(6 * 3600))"}"#) == .init(text: "5h – · 7d 40%", worst: 40))
// nulls and garbage
assert(reading(#"{"five_hour":null,"seven_day":null}"#) == .init(text: "5h – · 7d –", worst: 0))
assert(reading("not json") == nil)

assert(Activity.elapsed(5) == "5s")
assert(Activity.elapsed(65) == "1m 05s")
assert(Activity.elapsed(3 * 3600 + 120) == "3h 02m")
print("all checks passed")
