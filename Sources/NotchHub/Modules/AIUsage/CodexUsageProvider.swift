import Foundation

/// Codex CLI writes `event_msg` / `token_count` events into its rollout files, carrying the
/// server's own rate-limit snapshot: `rate_limits.primary` (5-hour) and `.secondary` (weekly).
enum CodexRateLimitParser {
    static func latest(fromText text: String, now: Date) -> [UsageWindow]? {
        for line in text.split(separator: "\n").reversed() where line.contains("rate_limits") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  payload["type"] as? String == "token_count",
                  let limits = payload["rate_limits"] as? [String: Any] else { continue }
            let stamp = (obj["timestamp"] as? String).flatMap(ISO8601.parse) ?? now
            let windows = ["primary", "secondary"].compactMap { key in
                (limits[key] as? [String: Any]).flatMap { window($0, observedAt: stamp, now: now) }
            }
            if !windows.isEmpty { return windows }
        }
        return nil
    }

    private static func window(_ raw: [String: Any], observedAt: Date, now: Date) -> UsageWindow? {
        guard let percent = (raw["used_percent"] as? NSNumber)?.doubleValue else { return nil }
        let minutes = (raw["window_minutes"] as? NSNumber)?.intValue ?? 0
        let resets: Date? = {
            if let at = (raw["resets_at"] as? NSNumber)?.doubleValue { return Date(timeIntervalSince1970: at) }
            if let inSec = (raw["resets_in_seconds"] as? NSNumber)?.doubleValue { return observedAt + inSec }
            return nil
        }()
        let label = switch minutes {
        case 10080: "Weekly"
        case 0: "Limit"
        case ..<60: "\(minutes)m"
        default: "\(minutes / 60)h"
        }
        // The snapshot is only as fresh as the last Codex run; once its window has rolled over,
        // usage is back to zero.
        if let resets, resets <= now {
            return UsageWindow(label: label, usedFraction: 0, resetsAt: nil, detail: "Reset")
        }
        return UsageWindow(label: label, usedFraction: min(max(percent / 100, 0), 1), resetsAt: resets,
                           detail: String(format: "%.0f%% used", percent))
    }
}

struct CodexUsageProvider: UsageProvider {
    let codexHome: URL

    init(codexHome: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex")) {
        self.codexHome = codexHome
    }

    func fetch(now: Date) async -> ProviderUsage {
        var usage = ProviderUsage(id: "codex", name: "Codex CLI")
        let rollouts = recentRollouts(since: now - 8 * 86400)
        // The newest rollout may predate any token_count event, so fall back to older ones.
        for (url, modified) in rollouts.prefix(5) {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let windows = CodexRateLimitParser.latest(fromText: text, now: now) else { continue }
            usage.windows = windows
            usage.isActive = now.timeIntervalSince(rollouts[0].modified) < 120
            usage.subtitle = "Updated \(Countdown.format(from: modified, to: now)) ago"
            return usage
        }
        usage.state = .unavailable("No Codex sessions with rate-limit data in ~/.codex")
        return usage
    }

    private func recentRollouts(since cutoff: Date) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        var result: [(URL, Date)] = []
        for dir in ["sessions", "archived_sessions"] {
            guard let walker = FileManager.default.enumerator(at: codexHome.appending(path: dir),
                                                              includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in walker where url.pathExtension == "jsonl" {
                guard let modified = try? url.resourceValues(forKeys: Set(keys)).contentModificationDate,
                      modified >= cutoff else { continue }
                result.append((url, modified))
            }
        }
        return result.sorted { $0.1 > $1.1 }
    }
}
