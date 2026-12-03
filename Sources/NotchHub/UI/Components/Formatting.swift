import Foundation

enum ISO8601 {
    // ISO8601DateFormatter is thread-safe for parsing; it just isn't marked Sendable.
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()

    static func parse(_ string: String) -> Date? {
        fractional.date(from: string) ?? plain.date(from: string)
    }
}

enum Countdown {
    static func format(from now: Date, to target: Date) -> String {
        let total = Int(target.timeIntervalSince(now).rounded(.down))
        guard total > 0 else { return "now" }
        let d = total / 86400, h = total % 86400 / 3600, m = total % 3600 / 60, s = total % 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        if m > 0 { return String(format: "%dm %02ds", m, s) }
        return "\(s)s"
    }
}

enum ByteFormat {
    static func rate(_ bytesPerSecond: Double) -> String {
        let kb = bytesPerSecond / 1024
        if kb <= 0 { return "0 KB/s" }
        if kb < 1024 { return kb < 10 ? String(format: "%.1f KB/s", kb) : String(format: "%.0f KB/s", kb) }
        return String(format: "%.1f MB/s", kb / 1024)
    }

    static func tokens(_ n: Int) -> String {
        switch n {
        case ..<1000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fK", Double(n) / 1000)
        default: return String(format: "%.2fM", Double(n) / 1_000_000)
        }
    }

    static func memory(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }
}

enum PlaybackTime {
    /// 0:07, 3:41, 1:02:09.
    static func format(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
