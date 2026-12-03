import AppKit
import SwiftUI
import Testing
@testable import NotchHub

/// Renders the notch in each state to PNGs for visual review. Opt-in:
/// `NOTCHHUB_SNAPSHOT_DIR=/some/dir scripts/test.sh --filter Snapshot`
@MainActor
struct SnapshotRender {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"] != nil))
    func renderAllStates() async throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOTCHHUB_SNAPSHOT_DIR"]!)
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
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name).png"))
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
        services.media.apply(PlayerUpdate(title: "Song", artist: "Artist", album: "", state: "Playing", trackID: "1"), from: .music)
        try render("collapsed-playing", expanded: false, tab: .usage)
        for tab in NotchTab.allCases { try render("tab\(tab.rawValue)-\(tab.title)", expanded: true, tab: tab) }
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
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 2
        let rep = try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "menubar-grid.png"))
        services.system.stop()
    }
}
