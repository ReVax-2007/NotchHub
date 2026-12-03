import AppKit

/// A countdown started from the Live tab. While it runs, the collapsed notch shows what's left;
/// at the end it plays a sound and posts a notification.
@MainActor @Observable
final class NotchTimer {
    static let presets = [5, 15, 25, 50]

    private(set) var endsAt: Date?
    private(set) var duration: TimeInterval = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let onFinish: @MainActor () -> Void

    init(onFinish: @escaping @MainActor () -> Void = NotchTimer.announce) {
        self.onFinish = onFinish
    }

    var isRunning: Bool { endsAt != nil }

    func start(seconds: TimeInterval, now: Date = .now) {
        duration = seconds
        schedule(until: now.addingTimeInterval(seconds))
    }

    /// Adds time to a running timer; the ring's full length grows with it.
    func extend(by seconds: TimeInterval) {
        guard let endsAt else { return }
        duration += seconds
        schedule(until: endsAt.addingTimeInterval(seconds))
    }

    func cancel() {
        task?.cancel()
        task = nil
        endsAt = nil
    }

    func remaining(at date: Date) -> TimeInterval {
        max(endsAt?.timeIntervalSince(date) ?? 0, 0)
    }

    /// Share of the time still left, 1 → 0.
    func fraction(at date: Date) -> Double {
        duration > 0 ? remaining(at: date) / duration : 0
    }

    private func schedule(until end: Date) {
        task?.cancel()
        endsAt = end
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            self.endsAt = nil
            self.task = nil
            self.onFinish()
        }
    }

    static func announce() {
        NSSound(named: "Glass")?.play()
        Task { await LocalNotifications.post(id: "timer-\(Date().timeIntervalSince1970)", title: "Timer done", sound: false) }
    }

    /// "12:05", or "1:02:00" past an hour.
    static func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// For the 30 pt ear: "12m", or "45s" in the last minute.
    static func short(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return s < 60 ? "\(s)s" : "\(Int((Double(s) / 60).rounded(.up)))m"
    }
}
