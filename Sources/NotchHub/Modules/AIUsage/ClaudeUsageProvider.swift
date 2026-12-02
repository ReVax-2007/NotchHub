import Foundation

struct ClaudeUsageEntry: Equatable {
    let date: Date
    let tokens: Int
    /// message id + request id; streaming writes the same message several times.
    let key: String
}

/// Parses Claude Code transcripts (`~/.claude/projects/**/*.jsonl`).
enum ClaudeLogParser {
    /// Counts input + output + cache-creation tokens. Cache reads are excluded: they dominate raw
    /// totals by 10-100x but weigh little against plan limits, so including them makes every
    /// session look exhausted.
    static func entry(fromLine line: Substring) -> ClaudeUsageEntry? {
        guard line.contains("\"usage\""),
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let message = obj["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let stamp = obj["timestamp"] as? String,
              let date = ISO8601.parse(stamp)
        else { return nil }
        func int(_ k: String) -> Int { (usage[k] as? NSNumber)?.intValue ?? 0 }
        let tokens = int("input_tokens") + int("output_tokens") + int("cache_creation_input_tokens")
        let id = message["id"] as? String ?? UUID().uuidString
        let request = obj["requestId"] as? String ?? ""
        return ClaudeUsageEntry(date: date, tokens: tokens, key: "\(id):\(request)")
    }

    static func entry(fromLine line: String) -> ClaudeUsageEntry? { entry(fromLine: Substring(line)) }

    static func entries(fromText text: String) -> [ClaudeUsageEntry] {
        var seen = Set<String>()
        return text.split(separator: "\n").compactMap { line in
            guard let e = entry(fromLine: line), seen.insert(e.key).inserted else { return nil }
            return e
        }
    }
}

struct TokenWindow: Equatable {
    let start: Date
    let end: Date
    var tokens: Int
}

enum UsageWindowMath {
    /// Groups usage into fixed-length windows. A window opens at the hour of its first message
    /// and stays open for `duration`; the next message after it closes opens a new one. This is
    /// how Claude's 5-hour sessions behave, and is applied to the weekly window as well.
    static func windows(entries: [ClaudeUsageEntry], duration: TimeInterval) -> [TokenWindow] {
        var result: [TokenWindow] = []
        for e in entries.sorted(by: { $0.date < $1.date }) {
            if var current = result.last, e.date < current.end {
                current.tokens += e.tokens
                result[result.count - 1] = current
            } else {
                let start = Date(timeIntervalSince1970: (e.date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
                result.append(TokenWindow(start: start, end: start + duration, tokens: e.tokens))
            }
        }
        return result
    }

    static func active(in windows: [TokenWindow], now: Date) -> TokenWindow? {
        guard let last = windows.last, now < last.end else { return nil }
        return last
    }
}

/// Reads Claude Code transcripts. Each file remembers how far it has been read, so a poll only
/// parses the lines appended since the last one.
actor ClaudeUsageProvider: UsageProvider {
    static let sessionLength: TimeInterval = 5 * 3600
    static let weekLength: TimeInterval = 7 * 86400
    /// How much history the windows are chained from. Every file touched in this span is read,
    /// so the history is complete; a shorter horizon than the weekly window would misplace it.
    static let historyLength: TimeInterval = 2 * weekLength

    private let projectsDir: URL
    private let limits = ClaudeLimitsClient()
    private var cache: [URL: (offset: UInt64, entries: [ClaudeUsageEntry])] = [:]

    init(projectsDir: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/projects")) {
        self.projectsDir = projectsDir
    }

    func fetch(now: Date) async -> ProviderUsage {
        var usage = ProviderUsage(id: "claude", name: "Claude Code")
        let files = recentTranscripts(since: now - Self.weekLength - 3600)
        usage.isActive = files.contains { now.timeIntervalSince($0.modified) < 120 }
        // The account's real limits when Anthropic answers; otherwise the estimate below.
        if let answer = await limits.limits(now: now) {
            usage.windows = answer.windows
            // Older than one refresh cycle means the latest requests failed.
            let stale = now.timeIntervalSince(answer.date) > LimitsSchedule.reuseFor + 60
            usage.subtitle = stale ? "Your plan's limits, as of \(answer.date.formatted(date: .omitted, time: .shortened))"
                                   : "Your plan's limits"
            return usage
        }
        guard !files.isEmpty else {
            usage.state = .unavailable("No Claude Code transcripts in the last 7 days")
            return usage
        }
        let entries = loadEntries(now: now)

        let sessions = UsageWindowMath.windows(entries: entries, duration: Self.sessionLength)
        let weeks = UsageWindowMath.windows(entries: entries, duration: Self.weekLength)
        let session = UsageWindowMath.active(in: sessions, now: now)
        let week = UsageWindowMath.active(in: weeks, now: now)

        let budgets = UsageSettings.claudeBudgets
        // Without a configured budget, the busiest finished session stands in as the limit.
        let sessionBudget = budgets.session > 0 ? budgets.session : sessions.dropLast(session == nil ? 0 : 1).map(\.tokens).max() ?? 0

        usage.windows = [
            UsageWindow(label: "Session", usedFraction: fraction(session?.tokens ?? 0, of: sessionBudget),
                        resetsAt: session?.end,
                        detail: "\(ByteFormat.tokens(session?.tokens ?? 0)) of \(sessionBudget > 0 ? ByteFormat.tokens(sessionBudget) : "—")"),
            UsageWindow(label: "Weekly", usedFraction: fraction(week?.tokens ?? 0, of: budgets.weekly),
                        resetsAt: week?.end,
                        detail: "\(ByteFormat.tokens(week?.tokens ?? 0)) of \(budgets.weekly > 0 ? ByteFormat.tokens(budgets.weekly) : "—")"),
        ]
        usage.subtitle = budgets.session > 0 ? "Token budget" : "vs. your peak session"
        usage.isEstimate = true
        usage.isActive = files.contains { now.timeIntervalSince($0.modified) < 120 }
        return usage
    }

    private func fraction(_ used: Int, of budget: Int) -> Double? {
        budget > 0 ? min(Double(used) / Double(budget), 1) : nil
    }

    /// Usage entries from the last `historyLength`, deduplicated across files.
    func loadEntries(now: Date) -> [ClaudeUsageEntry] {
        let cutoff = now - Self.historyLength
        let files = recentTranscripts(since: cutoff)
        cache = cache.filter { key, _ in files.contains { $0.url == key } }
        var seen = Set<String>()
        var entries: [ClaudeUsageEntry] = []
        for (url, _) in files {
            for e in entriesFor(url, cutoff: cutoff) where seen.insert(e.key).inserted {
                entries.append(e)
            }
        }
        return entries
    }

    private func entriesFor(_ url: URL, cutoff: Date) -> [ClaudeUsageEntry] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var (offset, entries) = cache[url] ?? (0, [])
        if size < offset { (offset, entries) = (0, []) }  // rewritten or truncated: start over
        if size > offset {
            try? handle.seek(toOffset: offset)
            let data = (try? handle.readToEnd()) ?? Data()
            // Only whole lines: the last one may still be being written.
            if let end = data.lastIndex(of: UInt8(ascii: "\n")) {
                let complete = data[data.startIndex...end]
                entries += ClaudeLogParser.entries(fromText: String(decoding: complete, as: UTF8.self))
                offset += UInt64(complete.count)
            }
        }
        entries.removeAll { $0.date < cutoff }
        cache[url] = (offset, entries)
        return entries
    }

    private func recentTranscripts(since cutoff: Date) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: projectsDir, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return [] }
        var result: [(URL, Date)] = []
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate, modified >= cutoff else { continue }
            result.append((url, modified))
        }
        return result
    }
}
