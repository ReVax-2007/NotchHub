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

    /// How early before its start a meeting's Join button shows on the closed notch, and how long
    /// after its start it stays (for joining late).
    static let joinLead: TimeInterval = 60
    static let joinGrace: TimeInterval = 10 * 60

    /// The meeting to offer a Join button for on the closed notch: one with a link that starts
    /// within a minute or started less than ten minutes ago, and that you haven't joined from it.
    static func joinable(_ events: [UpcomingEvent], now: Date, joined: Set<String> = []) -> UpcomingEvent? {
        events.filter { event in
            event.link != nil && !event.isAllDay && !joined.contains(event.id) && event.end > now
                && event.start.timeIntervalSince(now) <= joinLead && now.timeIntervalSince(event.start) < joinGrace
        }
        .min { $0.start < $1.start }
    }

    /// The right ear beside the Join button: "1m" before the start, "now" after.
    static func joinLabel(_ event: UpcomingEvent, now: Date) -> String {
        event.start > now ? "\(Int((event.start.timeIntervalSince(now) / 60).rounded(.up)))m" : "now"
    }

    /// "in 12 min", "now", "at 14:30", "tomorrow 09:00", "Friday 09:00".
    static func when(_ event: UpcomingEvent, now: Date, calendar: Calendar = .current) -> String {
        if event.start <= now { return "Now · until \(event.end.formatted(date: .omitted, time: .shortened))" }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "In \(minutes) min" }
        let time = event.start.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(event.start, inSameDayAs: now) { return "At \(time)" }
        return "\(dayTitle(event.start, now: now, calendar: calendar)) \(time)"
    }

    /// How many days the Calendar page looks ahead, today included.
    static let agendaDays = 7

    static func agendaEnd(now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: agendaDays, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(Double(agendaDays) * 86_400)
    }

    /// Events not over yet, by start; all-day events first within their day.
    static func agenda(_ events: [UpcomingEvent], now: Date) -> [UpcomingEvent] {
        events.filter { $0.end > now }.sorted {
            ($0.start, $0.isAllDay ? 0 : 1, $0.title) < ($1.start, $1.isAllDay ? 0 : 1, $1.title)
        }
    }

    /// The agenda by day. An event that started on an earlier day and is still going counts as today.
    static func days(_ agenda: [UpcomingEvent], now: Date, calendar: Calendar = .current) -> [(day: Date, events: [UpcomingEvent])] {
        let today = calendar.startOfDay(for: now)
        let grouped = Dictionary(grouping: agenda) { max(calendar.startOfDay(for: $0.start), today) }
        return grouped.keys.sorted().map { day in
            (day, grouped[day]!.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) })
        }
    }

    /// "Today", "Tomorrow", then the weekday ("Friday") within the week.
    static func dayTitle(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        return date.formatted(.dateTime.weekday(.wide))
    }

    /// "09:00 – 09:30", or "All day".
    static func timeRange(_ event: UpcomingEvent) -> String {
        if event.isAllDay { return "All day" }
        return "\(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
    }
}

/// The Calendar page's next event and agenda, and the closed notch's Join button, read with
/// EventKit. Nothing is read until you allow calendar access; events never leave the Mac.
@MainActor @Observable
final class CalendarService {
    enum Access { case notAsked, denied, allowed }

    /// Set by `refresh()`; the screenshot run sets it directly.
    var access: Access = CalendarService.currentAccess
    private(set) var next: UpcomingEvent?
    /// A meeting about to start, for the closed notch's Join button.
    private(set) var joinable: UpcomingEvent?
    /// Everything not over yet in the next `CalendarMath.agendaDays` days, in order.
    private(set) var agenda: [UpcomingEvent] = []
    /// Whether a Google account's calendars are on this Mac.
    private(set) var hasGoogle = false

    @ObservationIgnored private var events: [UpcomingEvent] = []
    @ObservationIgnored private var queriedAt: Date?
    @ObservationIgnored private var joined: Set<String> = []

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

    /// Google Calendar comes in through macOS: sign in to Google once in Internet Accounts and
    /// Calendar keeps its calendars in sync, so EventKit (and NotchHub) always has them. NotchHub
    /// never sees the Google password or token.
    static func openInternetAccounts() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// A Google account's calendar source is named after the account ("Google", or its address).
    nonisolated static func isGoogle(sourceTitle: String) -> Bool {
        let title = sourceTitle.lowercased()
        return title.contains("google") || title.hasSuffix("@gmail.com") || title.hasSuffix("@googlemail.com")
    }

    static var googleConnected: Bool {
        currentAccess == .allowed && EKEventStore().sources.contains { isGoogle(sourceTitle: $0.title) }
    }

    func requestAccess() {
        guard access == .notAsked else { return PrivacyPane.open("Privacy_Calendars") }
        Task {
            _ = try? await store.requestFullAccessToEvents()
            refresh()
        }
    }

    /// Reference-counted. The app holds one subscription for the Join button, the Calendar page another.
    /// Every 15 seconds it re-picks from the events it has, so the Join button appears on time;
    /// EventKit is asked again once a minute, or as soon as the calendar changes.
    func start() {
        subscribers += 1
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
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

    private func tick() {
        if let queriedAt, Date().timeIntervalSince(queriedAt) < 60 {
            apply(events, now: .now)
        } else {
            refresh()
        }
    }

    func refresh() {
        let now = Date()
        queriedAt = now
        access = Self.currentAccess
        guard access == .allowed else { return apply([], now: now) }
        hasGoogle = store.sources.contains { Self.isGoogle(sourceTitle: $0.title) }
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-12 * 3600),
                                                 end: CalendarMath.agendaEnd(now: now), calendars: nil)
        let found = store.events(matching: predicate)
            .filter { $0.status != .canceled && !Self.declined($0) }
            .map { event in
                UpcomingEvent(id: event.calendarItemIdentifier, title: event.title ?? "Untitled", start: event.startDate,
                              end: event.endDate, isAllDay: event.isAllDay, calendarColor: event.calendar?.color,
                              link: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }
                                  .lazy.compactMap(CalendarMath.meetingLink(in:)).first)
            }
        apply(found, now: now)
    }

    /// Picks what to show from a list of events. Internal so the screenshot run can set it.
    func apply(_ events: [UpcomingEvent], now: Date) {
        self.events = events
        let next = CalendarMath.pick(events, now: now)
        if next != self.next { self.next = next }
        let agenda = CalendarMath.agenda(events, now: now)
        if agenda != self.agenda { self.agenda = agenda }
        let joinable = CalendarMath.joinable(events, now: now, joined: joined)
        if joinable != self.joinable { self.joinable = joinable }
    }

    /// Opens the meeting link and takes the Join button off the notch.
    func join(_ event: UpcomingEvent) {
        guard let link = event.link else { return }
        NSWorkspace.shared.open(link)
        joined.insert(event.id)
        apply(events, now: .now)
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
