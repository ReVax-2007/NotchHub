import Foundation
import Testing
@testable import NotchHub

private func date(_ s: String) -> Date { ISO8601.parse(s)! }

struct ClaudeParserTests {
    @Test func parsesAssistantUsageLine() throws {
        let line = """
        {"type":"assistant","requestId":"req_1","timestamp":"2026-11-29T10:15:30.123Z","message":{"id":"msg_1","usage":{"input_tokens":10,"output_tokens":200,"cache_creation_input_tokens":1000,"cache_read_input_tokens":50000}}}
        """
        let e = try #require(ClaudeLogParser.entry(fromLine: Substring(line)))
        #expect(e.tokens == 1210)  // cache reads excluded
        #expect(e.key == "msg_1:req_1")
        #expect(e.date == date("2026-11-29T10:15:30.123Z"))
    }

    @Test func ignoresLinesWithoutUsage() {
        #expect(ClaudeLogParser.entry(fromLine: #"{"type":"user","timestamp":"2026-11-29T10:15:30Z"}"#) == nil)
        #expect(ClaudeLogParser.entry(fromLine: "not json") == nil)
    }

    @Test func dedupesRepeatedStreamingChunks() {
        let text = """
        {"requestId":"r","timestamp":"2026-11-29T10:00:00Z","message":{"id":"m","usage":{"input_tokens":5,"output_tokens":5}}}
        {"requestId":"r","timestamp":"2026-11-29T10:00:01Z","message":{"id":"m","usage":{"input_tokens":5,"output_tokens":5}}}
        {"requestId":"r2","timestamp":"2026-11-29T10:00:02Z","message":{"id":"m2","usage":{"input_tokens":1,"output_tokens":1}}}
        """
        let entries = ClaudeLogParser.entries(fromText: text)
        #expect(entries.count == 2)
        #expect(entries.map(\.tokens).reduce(0, +) == 12)
    }
}

struct WindowMathTests {
    let fiveHours: TimeInterval = 5 * 3600

    @Test func windowStartsAtFloorOfHourAndSplitsAfterDuration() {
        let entries = [
            ClaudeUsageEntry(date: date("2026-11-29T09:42:00Z"), tokens: 100, key: "a"),
            ClaudeUsageEntry(date: date("2026-11-29T13:59:00Z"), tokens: 50, key: "b"),
            ClaudeUsageEntry(date: date("2026-11-29T14:00:00Z"), tokens: 7, key: "c"),
        ]
        let windows = UsageWindowMath.windows(entries: entries, duration: fiveHours)
        #expect(windows.count == 2)
        #expect(windows[0].start == date("2026-11-29T09:00:00Z"))
        #expect(windows[0].end == date("2026-11-29T14:00:00Z"))
        #expect(windows[0].tokens == 150)
        #expect(windows[1].start == date("2026-11-29T14:00:00Z"))
        #expect(windows[1].tokens == 7)
    }

    @Test func activeWindowOnlyWhileNowBeforeEnd() {
        let entries = [ClaudeUsageEntry(date: date("2026-11-29T09:42:00Z"), tokens: 1, key: "a")]
        let windows = UsageWindowMath.windows(entries: entries, duration: fiveHours)
        #expect(UsageWindowMath.active(in: windows, now: date("2026-11-29T13:00:00Z")) != nil)
        #expect(UsageWindowMath.active(in: windows, now: date("2026-11-29T14:00:00Z")) == nil)
    }

    @Test func unsortedInputIsHandled() {
        let entries = [
            ClaudeUsageEntry(date: date("2026-11-29T14:30:00Z"), tokens: 1, key: "b"),
            ClaudeUsageEntry(date: date("2026-11-29T09:10:00Z"), tokens: 1, key: "a"),
        ]
        let windows = UsageWindowMath.windows(entries: entries, duration: fiveHours)
        #expect(windows.count == 2)
    }
}

struct CodexParserTests {
    @Test func readsLatestRateLimitsWithAbsoluteReset() throws {
        let lines = """
        {"timestamp":"2026-11-29T10:00:00Z","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary":{"used_percent":10.0,"window_minutes":300,"resets_at":1795953600},"secondary":{"used_percent":3.0,"window_minutes":10080,"resets_at":1796436000}}}}
        {"timestamp":"2026-11-29T10:05:00Z","type":"response_item","payload":{"type":"message"}}
        {"timestamp":"2026-11-29T10:06:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1795953600},"secondary":{"used_percent":12.0,"window_minutes":10080,"resets_at":1796436000}}}}
        """
        let windows = try #require(CodexRateLimitParser.latest(fromText: lines, now: date("2026-11-29T10:10:00Z")))
        #expect(windows.count == 2)
        #expect(windows[0].label == "5h")
        #expect(windows[0].usedFraction == 0.425)
        #expect(windows[0].resetsAt == Date(timeIntervalSince1970: 1795953600))
        #expect(windows[1].label == "Weekly")
    }

    @Test func relativeResetIsAnchoredToLineTimestamp() throws {
        let line = #"{"timestamp":"2026-11-29T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":50,"window_minutes":300,"resets_in_seconds":600}}}}"#
        let windows = try #require(CodexRateLimitParser.latest(fromText: line, now: date("2026-11-29T10:01:00Z")))
        #expect(windows[0].resetsAt == date("2026-11-29T10:10:00Z"))
    }

    @Test func elapsedWindowReportsZeroUsage() throws {
        let line = #"{"timestamp":"2026-11-29T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":90,"window_minutes":300,"resets_in_seconds":60}}}}"#
        let windows = try #require(CodexRateLimitParser.latest(fromText: line, now: date("2026-11-29T12:00:00Z")))
        #expect(windows[0].usedFraction == 0)
        #expect(windows[0].resetsAt == nil)
    }

    @Test func noRateLimitsReturnsNil() {
        #expect(CodexRateLimitParser.latest(fromText: #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":null}}"#, now: .now) == nil)
    }
}

struct AntigravityParserTests {
    @Test func parsesPerModelQuota() throws {
        let json = """
        {"userStatus":{"planStatus":{"planInfo":{"planName":"Pro"}},"cascadeModelConfigData":{"clientModelConfigs":[
          {"label":"Gemini Pro","quotaInfo":{"remainingFraction":0.25,"resetTime":"2026-12-01T04:00:00Z"}},
          {"label":"Claude Sonnet","quotaInfo":{"remainingFraction":1,"resetTime":"2026-12-07T04:05:19Z"}},
          {"label":"No quota model"}
        ]}}}
        """
        let status = try AntigravityStatusParser.parse(Data(json.utf8))
        #expect(status.plan == "Pro")
        #expect(status.windows.count == 2)
        #expect(status.windows[0].label == "Gemini Pro")  // most used first
        #expect(status.windows[0].usedFraction == 0.75)
        #expect(status.windows[0].resetsAt == date("2026-12-01T04:00:00Z"))
    }

    @Test func missingRemainingFractionMeansExhausted() throws {
        let json = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"label":"M","quotaInfo":{"resetTime":"2026-12-01T04:00:00Z"}}]}}}"#
        let status = try AntigravityStatusParser.parse(Data(json.utf8))
        #expect(status.windows[0].usedFraction == 1)
    }

    @Test func skipsDisabledAndQuotalessModels() throws {
        let json = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"label":"Off","quotaInfo":{},"disabled":true},{"label":"Empty","quotaInfo":{}},{"label":"On","quotaInfo":{"remainingFraction":0.5,"resetTime":"2026-12-01T04:00:00Z"}}]}}}"#
        let status = try AntigravityStatusParser.parse(Data(json.utf8))
        #expect(status.windows.map(\.label) == ["On"])
    }

    @Test func collapsesEffortVariantsOfOneModel() throws {
        let json = #"{"userStatus":{"cascadeModelConfigData":{"clientModelConfigs":[{"label":"Gemini 4 Hydrogen (High)","quotaInfo":{"remainingFraction":1,"resetTime":"2026-12-07T04:00:00Z"}},{"label":"Gemini 4 Hydrogen (Low)","quotaInfo":{"remainingFraction":1,"resetTime":"2026-12-07T04:00:00Z"}},{"label":"Claude Opus 4.6 (Thinking)","quotaInfo":{"remainingFraction":0.4,"resetTime":"2026-12-07T04:00:00Z"}}]}}}"#
        let status = try AntigravityStatusParser.parse(Data(json.utf8))
        #expect(status.windows.map(\.label) == ["Claude Opus 4.6", "Gemini 4 Hydrogen"])
    }

    @Test func rejectsNonStatusPayload() {
        #expect(throws: (any Error).self) { try AntigravityStatusParser.parse(Data("{}".utf8)) }
    }
}

struct ClaudeTranscriptLoadingTests {
    func line(_ id: String, _ date: Date, tokens: Int) -> String {
        let stamp = ISO8601DateFormatter().string(from: date)
        return #"{"timestamp":"\#(stamp)","requestId":"r\#(id)","message":{"id":"m\#(id)","usage":{"input_tokens":\#(tokens),"output_tokens":0}}}"#
    }

    func makeDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appending(path: "proj"), withIntermediateDirectories: true)
        return dir
    }

    func append(_ text: String, to url: URL) throws {
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    @Test func readsAppendedLinesAndWaitsForPartialOnes() async throws {
        let dir = try makeDir()
        let file = dir.appending(path: "proj/s.jsonl")
        let now = Date()
        let provider = ClaudeUsageProvider(projectsDir: dir)
        try append(line("1", now - 60, tokens: 10) + "\n" + line("2", now - 50, tokens: 20) + "\n", to: file)
        #expect(await provider.loadEntries(now: now).map(\.tokens).reduce(0, +) == 30)

        let third = line("3", now - 40, tokens: 5)
        try append(String(third.prefix(30)), to: file)  // a line still being written
        #expect(await provider.loadEntries(now: now).count == 2)
        try append(String(third.dropFirst(30)) + "\n", to: file)
        #expect(await provider.loadEntries(now: now).map(\.tokens).reduce(0, +) == 35)
    }

    @Test func rereadsATruncatedFile() async throws {
        let dir = try makeDir()
        let file = dir.appending(path: "proj/s.jsonl")
        let now = Date()
        let provider = ClaudeUsageProvider(projectsDir: dir)
        try append(line("1", now - 60, tokens: 10) + "\n" + line("2", now - 50, tokens: 20) + "\n", to: file)
        _ = await provider.loadEntries(now: now)
        try Data((line("9", now - 10, tokens: 7) + "\n").utf8).write(to: file)
        #expect(await provider.loadEntries(now: now).map(\.tokens) == [7])
    }

    @Test func dropsEntriesOlderThanTheHistoryHorizon() async throws {
        let dir = try makeDir()
        let file = dir.appending(path: "proj/s.jsonl")
        let now = Date()
        let provider = ClaudeUsageProvider(projectsDir: dir)
        try append(line("old", now - 15 * 86400, tokens: 99) + "\n" + line("new", now - 60, tokens: 1) + "\n", to: file)
        #expect(await provider.loadEntries(now: now).map(\.tokens) == [1])
    }
}
