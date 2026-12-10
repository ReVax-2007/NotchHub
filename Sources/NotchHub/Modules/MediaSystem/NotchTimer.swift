import AppKit

/// A countdown started from the Live page. While it runs, the collapsed notch shows what's left;
/// at the end it plays a sound and posts a notification. A running timer is saved, so it carries
/// on after NotchHub quits or the Mac restarts. One that ran out meanwhile gets a silent notification.
@MainActor @Observable
final class NotchTimer {
    static let presets = [5, 15, 25, 50]
    /// Longest timer accepted: a day.
    static let maximum: TimeInterval = 24 * 3600

    private(set) var endsAt: Date?
    private(set) var duration: TimeInterval = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let onFinish: @MainActor () -> Void
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, now: Date = .now,
         onFinish: @escaping @MainActor () -> Void = NotchTimer.announce,
         onMissed: @MainActor (Date) -> Void = NotchTimer.announceMissed) {
        self.defaults = defaults
        self.onFinish = onFinish
        let saved = defaults.double(forKey: SettingsKey.timerEndsAt)
        let length = defaults.double(forKey: SettingsKey.timerDuration)
        if saved > now.timeIntervalSince1970, length > 0 {
            duration = length
            schedule(until: Date(timeIntervalSince1970: saved))
        } else {
            if saved > 0, length > 0 { onMissed(Date(timeIntervalSince1970: saved)) }
            save(nil)
        }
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
        save(nil)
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
        save(end)
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0)))
            guard !Task.isCancelled, let self else { return }
            self.endsAt = nil
            self.task = nil
            self.save(nil)
            self.onFinish()
        }
    }

    private func save(_ end: Date?) {
        if let end {
            defaults.set(end.timeIntervalSince1970, forKey: SettingsKey.timerEndsAt)
            defaults.set(duration, forKey: SettingsKey.timerDuration)
        } else {
            defaults.removeObject(forKey: SettingsKey.timerEndsAt)
            defaults.removeObject(forKey: SettingsKey.timerDuration)
        }
    }

    /// Reads a typed length: "10" (minutes), "1:30" or "1:02:00", "90s", "45 sec", "2h",
    /// "1h 30m", "1.5h". Nil when it isn't a length, is zero, or is longer than a day.
    static func parse(_ text: String) -> TimeInterval? {
        let input = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty else { return nil }
        var seconds: TimeInterval
        if input.contains(":") {
            let parts = input.split(separator: ":", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard (2...3).contains(parts.count), parts.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
            let values = parts.compactMap { $0 }
            guard values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
            seconds = TimeInterval(values.reduce(0) { $0 * 60 + $1 })
        } else if let minutes = Double(input) {
            seconds = minutes * 60
        } else {
            let units: [(String, TimeInterval)] = [("hours", 3600), ("hour", 3600), ("hrs", 3600), ("hr", 3600), ("h", 3600),
                                                   ("minutes", 60), ("minute", 60), ("mins", 60), ("min", 60), ("m", 60),
                                                   ("seconds", 1), ("second", 1), ("secs", 1), ("sec", 1), ("s", 1)]
            let scanner = Scanner(string: input)
            scanner.charactersToBeSkipped = .whitespaces
            seconds = 0
            var found = false
            while !scanner.isAtEnd {
                guard let number = scanner.scanDouble(), number >= 0,
                      let unit = units.first(where: { scanner.scanString($0.0) != nil }) else { return nil }
                seconds += number * unit.1
                found = true
            }
            guard found else { return nil }
        }
        return seconds > 0 && seconds <= maximum ? seconds.rounded() : nil
    }

    static func announce() {
        NSSound(named: "Glass")?.play()
        Task { await LocalNotifications.post(id: "timer-\(Date().timeIntervalSince1970)", title: "Timer done", sound: false) }
    }

    /// For a timer that ended while NotchHub wasn't running.
    static func announceMissed(_ end: Date) {
        let time = end.formatted(date: Calendar.current.isDateInToday(end) ? .omitted : .abbreviated, time: .shortened)
        Task { await LocalNotifications.post(id: "timer-missed-\(end.timeIntervalSince1970)", title: "Timer done",
                                             body: "It ended at \(time), while NotchHub was closed.", sound: false) }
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
