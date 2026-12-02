import Foundation
import Testing
@testable import NotchHub

struct LimitsScheduleTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let windows = [UsageWindow(label: "Session", usedFraction: 0.4, resetsAt: nil)]

    @Test func failuresKeepTheLastGoodAnswer() throws {
        var schedule = LimitsSchedule()
        #expect(schedule.isDue(start))
        schedule.record(.success(windows), at: start)
        #expect(!schedule.isDue(start + 60))

        let later = start + LimitsSchedule.reuseFor
        #expect(schedule.isDue(later))
        schedule.record(.transient, at: later)
        let kept = try #require(schedule.current(later))
        #expect(kept.windows == windows && kept.date == start)
        #expect(schedule.isDue(later + 60))  // offline: retry on the next refresh
    }

    @Test func rejectionWaitsTheUsualInterval() {
        var schedule = LimitsSchedule()
        schedule.record(.rejected, at: start)
        #expect(!schedule.isDue(start + 60))
        #expect(schedule.isDue(start + LimitsSchedule.reuseFor))
        #expect(schedule.current(start) == nil)
    }

    @Test func goodAnswerExpiresAfterLongFailure() {
        var schedule = LimitsSchedule()
        schedule.record(.success(windows), at: start)
        #expect(schedule.current(start + LimitsSchedule.keepFor - 1) != nil)
        #expect(schedule.current(start + LimitsSchedule.keepFor) == nil)
    }

    @Test func waitingGivesUpWithoutStoppingTheTask() async {
        let slow = Task { try? await Task.sleep(for: .milliseconds(300)); return 7 }
        #expect(await Waiting.value(of: slow, timeout: .milliseconds(20)) == nil)
        #expect(await Waiting.value(of: slow, timeout: .seconds(5)) == 7)
    }
}

struct WindowResetTests {
    @Test func pastResetReadsAsReset() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let window = UsageWindow(label: "Session", usedFraction: 0.22, resetsAt: now - 1, detail: "22%")
        let shown = window.displayed(at: now)
        #expect(shown.usedFraction == 0 && shown.resetsAt == nil && shown.detail == "Reset")
        let future = UsageWindow(label: "Weekly", usedFraction: 0.5, resetsAt: now + 60)
        #expect(future.displayed(at: now) == future)
        let unknown = UsageWindow(label: "Weekly", usedFraction: nil, resetsAt: now - 1)
        #expect(unknown.displayed(at: now).usedFraction == nil)
    }
}

struct CodexWindowTests {
    @Test func labelsByDaysFromOneDayUp() {
        #expect(CodexRateLimitParser.label(minutes: 300) == "5h")
        #expect(CodexRateLimitParser.label(minutes: 45) == "45m")
        #expect(CodexRateLimitParser.label(minutes: 1440) == "Daily")
        #expect(CodexRateLimitParser.label(minutes: 10080) == "Weekly")
        #expect(CodexRateLimitParser.label(minutes: 43200) == "Monthly")
        #expect(CodexRateLimitParser.label(minutes: 2880) == "2d")
    }

    @Test func findsTheSnapshotBehindALongTail() throws {
        let snapshot = #"{"timestamp":"2026-11-29T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42,"window_minutes":300,"resets_at":1795953600}}}}"#
        let filler = #"{"type":"response_item","payload":{"text":""# + String(repeating: "x", count: 1000) + #""}}"#
        let body = [snapshot] + Array(repeating: filler, count: 200)  // ~200 KB after the snapshot
        let url = FileManager.default.temporaryDirectory.appending(path: "rollout-\(UUID()).jsonl")
        try (body.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let windows = try #require(CodexUsageProvider.latestLimits(in: url, now: Date(timeIntervalSince1970: 1795950000)))
        #expect(windows.first?.usedFraction == 0.42)
    }
}
