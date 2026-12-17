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

/// Reading Claude Code's sign-in through `/usr/bin/security`, with stand-in data only.
struct ClaudeCredentialToolTests {
    @Test func decodesWhatTheToolPrints() {
        let json = #"{"claudeAiOauth":{"accessToken":"test","expiresAt":1}}"#
        #expect(ClaudeCredentials.secret(fromToolOutput: Data((json + "\n").utf8)) == Data(json.utf8))
        // Non-text secrets come out as hex.
        #expect(ClaudeCredentials.secret(fromToolOutput: Data("7b2261223a317d\n".utf8)) == Data(#"{"a":1}"#.utf8))
        #expect(ClaudeCredentials.secret(fromToolOutput: Data("\n".utf8)) == nil)
        #expect(ClaudeCredentials.secret(fromToolOutput: Data()) == nil)
    }

    @Test func findsSuffixedKeychainItems() {
        #expect(ClaudeCredentials.isCredentialsService("Claude Code-credentials"))
        #expect(ClaudeCredentials.isCredentialsService("Claude Code-credentials-1a2b3c4d"))
        #expect(!ClaudeCredentials.isCredentialsService("Claude Code-write-check"))
        #expect(!ClaudeCredentials.isCredentialsService("Claude Safe Storage"))
        #expect(!ClaudeCredentials.isCredentialsService(nil))
    }

    @Test func refusalsAreTold() {
        #expect(ClaudeCredentials.failure(forExitStatus: 128) == .denied)
        #expect(ClaudeCredentials.failure(forExitStatus: 51) == .denied)
        #expect(ClaudeCredentials.failure(forExitStatus: 44) == .unavailable)  // not found
    }

    @Test func testsNeverReadTheRealKeychain() {
        #expect(ClaudeCredentials.stored() == .failure(.unavailable))
    }
}
