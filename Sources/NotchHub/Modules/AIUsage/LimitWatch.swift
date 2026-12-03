import Foundation
import UserNotifications

/// Notifies once when a real limit window reaches 80% and once at 95%. A window is identified by
/// its provider, label and reset time, so the next window notifies again.
enum LimitThresholds {
    static let levels = [0.8, 0.95]

    struct Crossing: Equatable {
        let key: String
        let provider: String
        let window: String
        let level: Double
        let fraction: Double
        let resetsAt: Date?
    }

    /// The highest level each window has newly reached. Reaching 95% straight away also counts as
    /// having seen 80%, so it doesn't notify twice.
    static func crossings(in usages: [ProviderUsage], notified: Set<String>) -> (new: [Crossing], seen: Set<String>) {
        var new: [Crossing] = []
        var seen = notified
        for usage in usages where usage.state == .ok && !usage.isEstimate {
            for window in usage.windows {
                guard let fraction = window.usedFraction else { continue }
                let reached = levels.filter { fraction >= $0 }
                guard let top = reached.max() else { continue }
                let keys = reached.map { key(usage.id, window, $0) }
                guard !notified.contains(key(usage.id, window, top)) else { continue }
                seen.formUnion(keys)
                new.append(Crossing(key: key(usage.id, window, top), provider: usage.name, window: window.label,
                                    level: top, fraction: fraction, resetsAt: window.resetsAt))
            }
        }
        return (new, seen)
    }

    static func key(_ provider: String, _ window: UsageWindow, _ level: Double) -> String {
        "\(provider)|\(window.label)|\(Int(window.resetsAt?.timeIntervalSince1970 ?? 0))|\(Int(level * 100))"
    }
}

@MainActor
final class LimitNotifier {
    private static let storeKey = "limitNotificationsSent"
    private var notified: Set<String> = Set(UserDefaults.standard.stringArray(forKey: storeKey) ?? [])

    func check(_ usages: [ProviderUsage]) {
        guard UserDefaults.standard.object(forKey: SettingsKey.limitNotifications) as? Bool ?? true else { return }
        let (crossings, seen) = LimitThresholds.crossings(in: usages, notified: notified)
        guard !crossings.isEmpty else { return }
        // Keep only keys of windows that may still be current, so the list doesn't grow forever.
        let current = Set(usages.flatMap { u in u.windows.flatMap { w in LimitThresholds.levels.map { LimitThresholds.key(u.id, w, $0) } } })
        notified = seen.intersection(current)
        UserDefaults.standard.set(Array(notified), forKey: Self.storeKey)
        Task { await post(crossings) }
    }

    private func post(_ crossings: [LimitThresholds.Crossing]) async {
        for crossing in crossings {
            await LocalNotifications.post(
                id: crossing.key,
                title: "\(crossing.provider): \(Int((crossing.fraction * 100).rounded()))% of \(crossing.window.lowercased()) limit",
                body: crossing.resetsAt.map { "Resets \($0.formatted(.relative(presentation: .named)))." } ?? "",
                sound: crossing.level >= 0.95)
        }
    }
}

/// Posts a notification, asking for permission the first time.
@MainActor
enum LocalNotifications {
    private static var authorized: Bool?

    static func post(id: String, title: String, body: String = "", sound: Bool) async {
        // UserNotifications needs a real app bundle; tests run without one.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        if authorized == nil {
            authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
        guard authorized == true else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = sound ? .default : nil
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }
}

/// A week of the percentages NotchHub has seen, one point per window every ten minutes, for the
/// sparklines under the rings. Stored in Application Support; estimates aren't recorded.
@MainActor @Observable
final class UsageHistory {
    struct Point: Codable, Equatable {
        let date: Date
        let fraction: Double
    }

    nonisolated static let span: TimeInterval = 7 * 86400
    nonisolated static let spacing: TimeInterval = 10 * 60

    private(set) var series: [String: [Point]]
    @ObservationIgnored private let file: URL?

    init(file: URL? = UsageHistory.defaultFile) {
        self.file = file
        series = file.flatMap { try? JSONDecoder().decode([String: [Point]].self, from: Data(contentsOf: $0)) } ?? [:]
    }

    nonisolated static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "NotchHub/usage-history.json")
    }

    static func key(_ provider: String, _ window: String) -> String { "\(provider)|\(window)" }

    func points(provider: String, window: String) -> [Point] { series[Self.key(provider, window)] ?? [] }

    func record(_ usage: ProviderUsage, at now: Date) {
        guard usage.state == .ok, !usage.isEstimate else { return }
        var changed = false
        for window in usage.windows {
            guard let fraction = window.usedFraction else { continue }
            let key = Self.key(usage.id, window.label)
            var points = series[key] ?? []
            if let last = points.last, now.timeIntervalSince(last.date) < Self.spacing { continue }
            points.append(Point(date: now, fraction: fraction))
            points.removeAll { now.timeIntervalSince($0.date) > Self.span }
            series[key] = points
            changed = true
        }
        if changed { save() }
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(series) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
