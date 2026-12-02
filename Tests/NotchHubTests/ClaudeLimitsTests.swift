import Foundation
import Testing
@testable import NotchHub

struct ClaudeLimitsTests {
    @Test func readsSessionAndWeeklyWindows() throws {
        let json = #"""
        {"five_hour":{"utilization":37.0,"resets_at":"2026-11-30T23:00:00.123456+00:00"},
         "seven_day":{"utilization":81.5,"resets_at":"2026-12-04T15:00:00+00:00"},
         "seven_day_opus":null,
         "seven_day_sonnet":{"utilization":12,"resets_at":null}}
        """#
        let windows = try #require(ClaudeLimitsParser.windows(from: Data(json.utf8)))
        #expect(windows.map(\.label) == ["Session", "Weekly", "Sonnet weekly"])
        #expect(windows[0].usedFraction == 0.37)
        #expect(windows[0].resetsAt == ISO8601.parse("2026-11-30T23:00:00.123Z"))
        #expect(windows[1].usedFraction == 0.815)
        #expect(windows[2].resetsAt == nil)
    }

    @Test func noLimitsListedMeansNil() {
        #expect(ClaudeLimitsParser.windows(from: Data(#"{"five_hour":null,"seven_day":null}"#.utf8)) == nil)
        #expect(ClaudeLimitsParser.windows(from: Data("not json".utf8)) == nil)
    }

    @Test func picksTheNewestUnexpiredCredential() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func cred(_ expires: TimeInterval) -> Data {
            Data(#"{"claudeAiOauth":{"accessToken":"t\#(Int(expires))","expiresAt":\#(Int(expires * 1000))}}"#.utf8)
        }
        let token = ClaudeCredentials.token(from: [cred(999_000), cred(1_000_500), cred(1_000_100)], now: now)
        #expect(token == "t1000500")
        #expect(ClaudeCredentials.token(from: [cred(999_000)], now: now) == nil)
    }
}
