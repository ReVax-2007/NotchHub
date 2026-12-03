import AppKit
import EventKit

struct UpcomingEvent: Equatable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay = false
    var calendarColor: NSColor?
    /// A Zoom, Meet, Teams or Webex link from the event's URL, location or notes.
    var link: URL?
}

enum CalendarMath {
    /// How soon a next event has to start to win over one already in progress.
    static let soon: TimeInterval = 15 * 60

    /// The event to show: the next one if it starts within `soon`, else the one in progress,
    /// else the next one. All-day events and ones already over are skipped.
    static func pick(_ events: [UpcomingEvent], now: Date) -> UpcomingEvent? {
        let timed = events.filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
        let next = timed.first { $0.start > now }
        let current = timed.last { $0.start <= now }
        if let next, next.start.timeIntervalSince(now) <= soon || current == nil { return next }
        return current
    }

    /// The first video-call link in the text.
    static func meetingLink(in text: String) -> URL? {
        let pattern = /https:\/\/(?:[\w-]+\.)*(?:zoom\.us\/(?:j|my|w)\/|meet\.google\.com\/|teams\.microsoft\.com\/l\/meetup-join\/|teams\.live\.com\/meet\/|[\w-]+\.webex\.com\/)[^\s<>"')]+/
        return text.firstMatch(of: pattern).flatMap { URL(string: String($0.output)) }
    }

    /// "in 12 min", "now", "at 14:30" (tomorrow: "tomorrow 09:00").
    static func when(_ event: UpcomingEvent, now: Date, calendar: Calendar = .current) -> String {
        if event.start <= now { return "Now · until \(event.end.formatted(date: .omitted, time: .shortened))" }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "In \(minutes) min" }
        let time = event.start.formatted(date: .omitted, time: .shortened)
        return calendar.isDate(event.start, inSameDayAs: now) ? "At \(time)" : "Tomorrow \(time)"
    }
}

/// The next calendar event for the Live tab, read with EventKit. Nothing is read until you
/// allow calendar access; events never leave the Mac.
@MainActor @Observable
final class CalendarService {
    enum Access { case notAsked, denied, allowed }

    private(set) var access: Access = CalendarService.currentAccess
    private(set) var next: UpcomingEvent?

    @ObservationIgnored private lazy var store = EKEventStore()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var subscribers = 0

    static var currentAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    func requestAccess() {
        guard access == .notAsked else { return PrivacyPane.open("Privacy_Calendars") }
        Task {
            _ = try? await store.requestFullAccessToEvents()
            refresh()
        }
    }

    /// Reference-counted, like SystemMonitor: reads while the Live tab is on screen.
    func start() {
        subscribers += 1
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        subscribers = max(subscribers - 1, 0)
        guard subscribers == 0 else { return }
        timer?.invalidate()
        timer = nil
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    func refresh() {
        access = Self.currentAccess
        guard access == .allowed else { next = nil; return }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600),
                                                 end: now.addingTimeInterval(24 * 3600), calendars: nil)
        let events = store.events(matching: predicate)
            .filter { $0.status != .canceled && !Self.declined($0) }
            .map { event in
                UpcomingEvent(id: event.calendarItemIdentifier, title: event.title ?? "Untitled", start: event.startDate,
                              end: event.endDate, isAllDay: event.isAllDay, calendarColor: event.calendar?.color,
                              link: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }
                                  .lazy.compactMap(CalendarMath.meetingLink(in:)).first)
            }
        next = CalendarMath.pick(events, now: now)
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
    }

    func open(_ event: UpcomingEvent) {
        // Calendar's own scheme for showing one event.
        let id = event.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.id
        if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more") { NSWorkspace.shared.open(url) }
    }
}
