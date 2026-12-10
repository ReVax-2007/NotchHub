import AppKit
import SwiftUI
import Testing
@testable import NotchHub

/// Draws a view through a real NSHostingView in a window, in dark appearance. ImageRenderer
/// can't draw AppKit-backed controls (scroll views, menus, pickers) and shows placeholders.
@MainActor
func write(_ view: some View, size: CGSize, to url: URL) throws {
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: .darkAqua)
    let host = NSHostingView(rootView: view)
    host.frame = NSRect(origin: .zero, size: size)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))  // let lazy grids and async images settle
    let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])?.write(to: url)
}

/// Renders the notch in each state to PNGs for visual review. Opt-in:
/// `NOTCHHUB_SNAPSHOT_DIR=/some/dir scripts/test.sh --filter Snapshot`
@MainActor
struct SnapshotRender {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"] != nil))
    func renderAllStates() async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"]!)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = NSApplication.shared
        let services = AppServices()
        services.usage.refresh()
        services.system.start()
        let started = Date()
        while services.usage.lastRefresh == nil, Date().timeIntervalSince(started) < 60 {
            try await Task.sleep(for: .milliseconds(100))
        }
        print("usage refresh took \(Date().timeIntervalSince(started))s")
        try await Task.sleep(for: .seconds(2))  // two system samples for CPU and network deltas

        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let geometry = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: 662, rightAreaWidth: 662,
                                             safeAreaTop: 32, menuBarHeight: 24)
        let panel = geometry.panelFrame(contentSize: NotchViewModel.expandedSize, screenFrame: screen)

        func render(_ name: String, expanded: Bool, tab: NotchTab) throws {
            let model = NotchViewModel(geometry: geometry)
            model.isExpanded = expanded
            model.select(tab, animated: false)
            let view = NotchRootView(model: model).withServices(services)
                .frame(width: panel.width, height: panel.height)
                .background(Color(white: 0.55))  // stand-in for a desktop so the shape reads
            try write(view, size: panel.size, to: dir.appending(path: "\(name).png"))
        }

        try render("collapsed", expanded: false, tab: .usage)
        for (event, session, cwd) in [("Notification", "s1", "/x/NotchHub"), ("Stop", "s2", "/x/api")] {
            services.agents.receive(["event": event, "session": session, "cwd": cwd, "bundle": "com.apple.Terminal",
                                     "message": event == "Stop" ? "" : "Claude needs your permission to use Bash"])
        }
        try await Task.sleep(for: .seconds(1))
        try render("collapsed-alerts", expanded: false, tab: .usage)
        try render("usage-alerts", expanded: true, tab: .usage)
        services.agents.dismissAll()
        services.media.apply(NowPlayingSnapshot(bundleID: "com.apple.Safari", title: "Song", artist: "Artist", isPlaying: true,
                                                duration: 214, elapsed: 83, timestamp: Date()))
        try render("collapsed-playing", expanded: false, tab: .usage)
        for tab in NotchTab.allCases { try render("tab\(tab.rawValue)-\(tab.title)", expanded: true, tab: tab) }
        services.media.apply(nil)
        services.timer.start(seconds: 12 * 60 + 5)
        try render("collapsed-timer", expanded: false, tab: .live)
        try render("live-timer", expanded: true, tab: .live)
        services.timer.cancel()
        services.volume.show(level: 0.62, muted: false)
        try render("collapsed-volume", expanded: false, tab: .usage)
        try await Task.sleep(for: VolumeWatcher.showFor + .milliseconds(200))  // let it hide again
        services.lowBattery.receive([DeviceBattery(name: "Magic Mouse", percent: 9, kind: "Mouse")])
        try render("collapsed-low-battery", expanded: false, tab: .usage)
        services.calendar.apply([UpcomingEvent(id: "m", title: "Design review", start: Date().addingTimeInterval(50),
                                               end: Date().addingTimeInterval(1850), link: URL(string: "https://meet.google.com/abc"))],
                                now: .now)
        try render("collapsed-join", expanded: false, tab: .usage)
        let day = Calendar.current.startOfDay(for: .now)
        func at(_ dayOffset: Int, _ hour: Double) -> Date { day.addingTimeInterval(Double(dayOffset) * 86_400 + hour * 3600) }
        services.calendar.start()  // already running, so opening the page doesn't reload real events over these
        services.calendar.access = .allowed
        services.calendar.apply([
            UpcomingEvent(id: "a", title: "Design review", start: Date().addingTimeInterval(8 * 60), end: Date().addingTimeInterval(38 * 60),
                          calendarColor: .systemOrange, link: URL(string: "https://meet.google.com/abc")),
            UpcomingEvent(id: "b", title: "Lunch with Sam", start: Date().addingTimeInterval(2 * 3600), end: Date().addingTimeInterval(3 * 3600),
                          calendarColor: .systemGreen),
            UpcomingEvent(id: "c", title: "Public holiday", start: at(1, 0), end: at(2, 0), isAllDay: true, calendarColor: .systemRed),
            UpcomingEvent(id: "d", title: "Weekly planning", start: at(1, 9.5), end: at(1, 10), calendarColor: .systemBlue,
                          link: URL(string: "https://us02web.zoom.us/j/1")),
            UpcomingEvent(id: "e", title: "Dentist", start: at(3, 15), end: at(3, 16), calendarColor: .systemPurple),
        ], now: .now)
        try render("calendar-week", expanded: true, tab: .calendar)
        services.calendar.stop()
        services.calendar.access = CalendarService.currentAccess
        services.calendar.apply([], now: .now)
        let field = TimerLengthField(start: { _ in }, close: {}).padding(10).frame(width: 178)
            .background(Color.black).environment(\.colorScheme, .dark)
        try write(field, size: CGSize(width: 178, height: 40), to: dir.appending(path: "timer-length-field.png"))
        // The menu bar grid needs Accessibility to scan; render it with this Mac's running apps.
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }.prefix(14)
        var items = apps.enumerated().map { i, app in
            MenuBarItem(id: "\(i)", pid: app.processIdentifier, appName: app.localizedName ?? "App", title: "",
                        displayName: app.localizedName ?? "App", frame: CGRect(x: CGFloat(i) * 30, y: 0, width: 30, height: 24),
                        windowID: nil, appIcon: app.icon, image: nil, placement: i % 5 == 0 ? .behindNotch : .hidden,
                        isMovable: true, isSystem: false)
        }
        for (i, title) in ["Wi‑Fi, connected", "Battery, 79 percent", "Focus", "Control Center"].enumerated() {
            items.append(MenuBarItem(id: "s\(i)", pid: 1, appName: "Control Center", title: title,
                                     displayName: MenuBarNaming.displayName(appName: "Control Center", title: title, siblings: 4, isSystem: true),
                                     frame: CGRect(x: 1200 + CGFloat(i) * 30, y: 0, width: 30, height: 24), windowID: nil, appIcon: nil,
                                     image: nil, placement: .visible, isMovable: title != "Control Center", isSystem: true))
        }
        let grid = MenuBarGrid(items: items, press: { _ in }, move: { _, _ in })
            .padding(24).frame(width: 680).background(Color.black).environment(\.colorScheme, .dark)
        try write(grid, size: CGSize(width: 728, height: 420), to: dir.appending(path: "menubar-grid.png"))
        services.system.stop()
    }
}
