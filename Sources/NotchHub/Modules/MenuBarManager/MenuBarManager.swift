import AppKit
import ApplicationServices
import OSLog
import ScreenCaptureKit

struct MenuBarItem: Identifiable {
    let id: String
    /// Stable across launches (the pid in `id` isn't): the app's bundle id and the item's name.
    var key: String = ""
    let pid: pid_t
    let appName: String
    let title: String
    let displayName: String
    /// Quartz global coordinates (origin top-left), as reported by Accessibility.
    let frame: CGRect
    let windowID: CGWindowID?
    let appIcon: NSImage?
    var image: NSImage?
    let placement: MenuBarPlacement
    /// Clock and Control Center are pinned by macOS and refuse to move.
    let isMovable: Bool
    /// Apple's Control Center modules: their app icon is meaningless, so they get a glyph.
    let isSystem: Bool

    var isTucked: Bool { placement != .visible }
    var section: MenuBarSection {
        switch placement {
        case .alwaysHidden: .alwaysHidden
        case .hidden, .behindNotch: .notch
        case .visible: .menuBar
        }
    }
}

/// Lists every app's status items, shows them in the notch and forwards clicks: Ice's job.
///
/// NotchHub owns one divider status item. Items left of it are the hidden section; while hiding,
/// the divider grows to 10,000pt and pushes them off-screen, so they only live in the notch.
@MainActor @Observable
final class MenuBarManager {
    private(set) var items: [MenuBarItem] = []
    private(set) var isTrusted = AXIsProcessTrusted()
    private(set) var canCaptureScreen = CGPreflightScreenCaptureAccess()
    private(set) var isBusy = false
    private(set) var isHidingSection: Bool
    /// Shown in the tray when an action can't be done; cleared by the next action.
    var lastError: String?

    @ObservationIgnored private var elements: [String: AXUIElement] = [:]
    @ObservationIgnored private var windows: [StatusWindow] = []
    @ObservationIgnored private var divider: NSStatusItem
    /// Left of the divider; items left of it stay hidden even while the hidden section is shown.
    @ObservationIgnored private let alwaysHiddenDivider: NSStatusItem
    @ObservationIgnored private var alwaysHiddenFrame: CGRect?
    @ObservationIgnored private var alwaysHiddenWindowID: CGWindowID?
    /// The divider's own frame, read through Accessibility: on macOS 26 Control Center hosts the
    /// status item's window, so the local button window doesn't report where it really is.
    @ObservationIgnored private var dividerFrame: CGRect?
    /// The divider's window keeps its id while its length changes; frames don't.
    @ObservationIgnored private var dividerWindowID: CGWindowID?
    /// A scan queries every running app and captures every item, so it's shared and reused.
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var lastScan: Date?
    @ObservationIgnored private var appsChanged = true
    /// A click is waiting for its menu to close; moves and other clicks wait their turn.
    @ObservationIgnored private var isPressing = false
    @ObservationIgnored private var rehideTask: Task<Void, Never>?
    @ObservationIgnored private let dividerClick = ClickTarget()

    private static let log = Logger(subsystem: "dev.notchhub.NotchHub", category: "menubar")
    private static let systemBundles: Set<String> = ["com.apple.controlcenter", "com.apple.systemuiserver"]

    init() {
        isHidingSection = UserDefaults.standard.bool(forKey: SettingsKey.menuBarHiding)
        divider = Self.makeDivider()
        // Created second, so macOS places it left of everything: the section starts out empty.
        alwaysHiddenDivider = Self.makeDivider(name: Self.alwaysHiddenName, title: Self.alwaysHiddenTitle)
        dividerClick.action = { [weak self] in self?.setHiding(!(self?.isHidingSection ?? true)) }
        divider.button?.target = dividerClick
        divider.button?.action = #selector(ClickTarget.fire)
        applyHiding()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.appsChanged = true }
            }
        }
    }

    nonisolated private static let dividerName = "NotchHubDivider"
    nonisolated private static let dividerTitle = "│"
    nonisolated private static let alwaysHiddenName = "NotchHubAlwaysHidden"
    /// A different glyph so the scan can tell the two dividers apart.
    nonisolated private static let alwaysHiddenTitle = "┊"

    private static func makeDivider(name: String = dividerName, title: String = dividerTitle) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = name
        item.button?.title = title
        item.button?.appearsDisabled = true
        return item
    }

    var tuckableCount: Int { items.filter { $0.isMovable && $0.placement == .visible }.count }
    /// Tuck-all has run; after that, items left in the menu bar are the user's choice.
    var hasTuckedAll: Bool { UserDefaults.standard.bool(forKey: SettingsKey.menuBarTucked) }

    #if DEBUG
    func debugClickDivider() { divider.button?.performClick(nil) }
    #endif

    /// Also what clicking the divider does, as in Ice.
    func setHiding(_ hide: Bool) {
        isHidingSection = hide
        UserDefaults.standard.set(hide, forKey: SettingsKey.menuBarHiding)
        applyHiding()
        rehideTask?.cancel()
        let delay = UserDefaults.standard.double(forKey: SettingsKey.menuBarRehideAfter)
        guard !hide, delay > 0 else { return }
        rehideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.setHiding(true)
        }
    }

    private func applyHiding() {
        divider.length = isHidingSection ? 10_000 : NSStatusItem.variableLength
        alwaysHiddenDivider.length = 10_000
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        isTrusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func requestScreenCapture() {
        canCaptureScreen = CGRequestScreenCaptureAccess()
    }

    // MARK: Scanning

    /// For the tray opening: rescans only when apps launched or quit, the last scan is a minute
    /// old, or permissions are still missing (a cheap check that notices a new grant).
    func refreshIfNeeded() async {
        let stale = lastScan.map { Date().timeIntervalSince($0) > 60 } ?? true
        guard appsChanged || stale || !isTrusted else { return }
        await refresh()
    }

    /// Scans now. Overlapping calls share one scan.
    func refresh() async {
        if let scanTask { return await scanTask.value }
        appsChanged = false
        let task = Task { await scan() }
        scanTask = task
        await task.value
        scanTask = nil
        lastScan = .now
    }

    private func scan() async {
        isTrusted = AXIsProcessTrusted()
        canCaptureScreen = CGPreflightScreenCaptureAccess()
        guard isTrusted else {
            Self.log.notice("scan skipped: Accessibility not granted")
            return
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let notch = Self.notchRange

        let windows = Self.statusWindows()
        self.windows = windows
        // Every app may own status items whoever hosts their windows, so ask each one over AX.
        let pids = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        let scanned = await Task.detached { Self.scanAccessibility(pids: pids) }.value
        let images = canCaptureScreen ? await Self.capture(windowIDs: windows.map(\.id)) : [:]

        dividerFrame = scanned.first { $0.pid == ownPID && $0.title == Self.dividerTitle }?.frame
        dividerWindowID = dividerFrame.flatMap { MenuBarLayout.matchWindow(frame: $0, in: windows) }?.id ?? dividerWindowID
        alwaysHiddenFrame = scanned.first { $0.pid == ownPID && $0.title == Self.alwaysHiddenTitle }?.frame
        alwaysHiddenWindowID = alwaysHiddenFrame.flatMap { MenuBarLayout.matchWindow(frame: $0, in: windows) }?.id
            ?? alwaysHiddenWindowID
        let others = scanned.filter { $0.pid != ownPID }

        let siblings = Dictionary(grouping: others, by: \.pid).mapValues(\.count)

        var newElements: [String: AXUIElement] = [:]
        items = others.map { s in
            let app = NSRunningApplication(processIdentifier: s.pid)
            let appName = app?.localizedName ?? "Unknown"
            let isSystem = app?.bundleIdentifier.map(Self.systemBundles.contains) ?? false
            let window = MenuBarLayout.matchWindow(frame: s.frame, in: windows)
            let id = "\(s.pid):\(s.identifier.isEmpty ? s.title : s.identifier):\(s.index)"
            newElements[id] = s.element
            let name = s.identifier.isEmpty ? (s.title.split(separator: ",").first.map(String.init) ?? s.title) : s.identifier
            return MenuBarItem(
                id: id, key: "\(app?.bundleIdentifier ?? appName)|\(name)", pid: s.pid, appName: appName, title: s.title,
                displayName: MenuBarNaming.displayName(appName: appName, title: s.title,
                                                       siblings: siblings[s.pid] ?? 1, isSystem: isSystem),
                frame: s.frame, windowID: window?.id, appIcon: app?.icon,
                image: window.flatMap { images[$0.id] }.map { NSImage(cgImage: $0, size: s.frame.size) },
                placement: MenuBarLayout.placement(minX: s.frame.minX, maxX: s.frame.maxX,
                                                   dividerMinX: dividerFrame?.minX, notch: notch,
                                                   alwaysHiddenMinX: alwaysHiddenFrame?.minX),
                isMovable: !s.identifier.hasPrefix("com.apple.menuextra.clock")
                    && !s.identifier.hasPrefix("com.apple.menuextra.controlcenter"),
                isSystem: isSystem)
        }
        .sorted { $0.frame.minX < $1.frame.minX }
        elements = newElements
        Self.log.notice("scan: \(self.items.count) items from \(siblings.count) apps, \(images.count) images, divider \(self.dividerFrame.map { "x=\(Int($0.minX))" } ?? "not found", privacy: .public)")
    }

    /// Status-item windows sit on `kCGStatusWindowLevel`.
    private static func statusWindows() -> [StatusWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let statusLevel = Int(CGWindowLevelForKey(.statusWindow))
        return list.compactMap { info in
            guard info[kCGWindowLayer as String] as? Int == statusLevel,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            return StatusWindow(id: id, pid: pid, frame: bounds)
        }
    }

    /// A pop-up menu from any app is on screen (its window sits on the pop-up menu level).
    private static func isAnyMenuOpen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains { $0[kCGWindowLayer as String] as? Int == menuLevel }
    }

    private struct ScannedItem: @unchecked Sendable {
        let element: AXUIElement
        let pid: pid_t
        let index: Int
        let title: String
        let identifier: String
        let frame: CGRect
    }

    /// Reads each app's `AXExtrasMenuBar` children. Runs off the main thread (which also lets
    /// NotchHub answer AX queries about its own divider); a hung app gets a short timeout.
    nonisolated private static func scanAccessibility(pids: Set<pid_t>) -> [ScannedItem] {
        var result: [ScannedItem] = []
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            guard let bar: AXUIElement = attribute(app, "AXExtrasMenuBar"),
                  let children: [AXUIElement] = attribute(bar, kAXChildrenAttribute) else { continue }
            for (index, child) in children.enumerated() {
                // Control Center lists empty placeholder slots (zero size); they aren't items.
                guard let frame = frame(of: child), frame.width > 0 else { continue }
                let title = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
                    .lazy.compactMap { (attribute(child, $0) as String?) }.first { !$0.isEmpty } ?? ""
                result.append(ScannedItem(element: child, pid: pid, index: index, title: title,
                                          identifier: attribute(child, kAXIdentifierAttribute) ?? "", frame: frame))
            }
        }
        return result
    }

    nonisolated private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let posValue: AXValue = attribute(element, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue, .cgPoint, &origin)
        AXValueGetValue(sizeValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    /// Captures each status window, including ones pushed off-screen. Needs Screen Recording.
    private static func capture(windowIDs: [CGWindowID]) async -> [CGWindowID: CGImage] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return [:] }
        let wanted = Set(windowIDs)
        let scale = NSScreen.screens.first?.backingScaleFactor ?? 2  // the menu bar's display
        var images: [CGWindowID: CGImage] = [:]
        for window in content.windows where wanted.contains(window.windowID) && window.frame.width > 0 && window.frame.width < 400 {
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            let filter = SCContentFilter(desktopIndependentWindow: window)
            images[window.windowID] = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        return images
    }

    // MARK: Actions

    /// Puts the divider next to Control Center so every other item falls into the hidden section,
    /// then hides it: menu bar items only appear in the notch from then on.
    ///
    /// The divider is recreated with macOS's "preferred position" default (points from the right
    /// edge) rather than ⌘-dragged: on a crowded notched bar the divider is often one of the
    /// items macOS can't draw, so there is nothing on screen to drag.
    func tuckAllIntoNotch() async {
        isBusy = true
        defer { isBusy = false }
        NSStatusBar.system.removeStatusItem(divider)
        UserDefaults.standard.set(1.0, forKey: "NSStatusItem Preferred Position \(Self.dividerName)")
        divider = Self.makeDivider()
        UserDefaults.standard.set(true, forKey: SettingsKey.menuBarTucked)
        setHiding(true)
        try? await Task.sleep(for: .milliseconds(500))
        await refresh()
    }

    /// Moves every item the layout names into its saved section, one at a time. Items the layout
    /// doesn't know (installed since) stay where they are.
    func apply(layout name: String) async {
        guard let layout = MenuBarLayouts.load()[name] else { return }
        lastError = nil
        for (key, section) in MenuBarLayouts.moves(to: layout, from: items) {
            guard let item = items.first(where: { $0.key == key }) else { continue }
            await move(item, to: section)
            if lastError != nil { return }
        }
    }

    /// Opens an item's menu without bringing the hidden section back: the divider shortens just
    /// enough to slide this one item into view, and stretches again once its menu closes.
    func press(_ item: MenuBarItem) async {
        if isPressing {
            // Another item's menu is still open: close it and carry on with this one.
            Self.pressEscape()
            let start = Date()
            while isPressing, Date().timeIntervalSince(start) < 2 { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard !isBusy, !isPressing else { return }
        isPressing = true
        defer { isPressing = false }
        lastError = nil
        var item = item
        let windowGone = item.windowID.map { id in !Self.statusWindows().contains { $0.id == id } } ?? false
        if elements[item.id] == nil || windowGone {
            // The app relaunched since the last scan: its element and window are new.
            await refresh()
            guard let fresh = items.first(where: { $0.appName == item.appName && $0.title == item.title }) else {
                lastError = "\(item.displayName) isn't in the menu bar anymore."
                return
            }
            item = fresh
        }
        guard let element = elements[item.id] else { return }
        let alwaysHidden = item.placement == .alwaysHidden
        guard alwaysHidden || (item.placement == .hidden && isHidingSection), let id = item.windowID else {
            return await click(item, element: element)
        }
        if alwaysHidden {
            // Close the gap so the item joins the hidden section for this click, and hide that
            // section if it's shown: the slide below parks the item where clicks are known to land.
            alwaysHiddenDivider.length = MenuBarLayout.minimumDividerLength
            divider.length = 10_000
            try? await Task.sleep(for: .milliseconds(300))
        }
        if !(await slideIntoView(id, for: .press)) {
            // Too far from the divider to slide in: reveal everything while its menu is open.
            divider.length = NSStatusItem.variableLength
            try? await Task.sleep(for: .milliseconds(300))
        }
        await click(item, element: element)
        // Some apps take about a second to show their menu; re-hiding before it appears would
        // pull the item out from under it.
        let clicked = Date()
        while !Self.isAnyMenuOpen(), Date().timeIntervalSince(clicked) < 1.5 { try? await Task.sleep(for: .milliseconds(100)) }
        // Any app's menu counts, so cap the wait in case one stays open for good.
        let deadline = Date().addingTimeInterval(60)
        while Self.isAnyMenuOpen(), Date() < deadline { try? await Task.sleep(for: .milliseconds(300)) }
        applyHiding()
    }

    /// Ice's routed click: events addressed to the item's window, so the cursor stays put and an
    /// undrawn item still gets it. Accessibility's press is the fallback.
    private func click(_ item: MenuBarItem, element: AXUIElement) async {
        if let id = item.windowID, let window = Self.statusWindows().first(where: { $0.id == id }),
           await MenuBarEventRouter.click(window: window, pid: window.pid) {
            Self.log.notice("click \(id): routed at x=\(Int(window.frame.minX))")
            return
        }
        Self.log.notice("click \(item.windowID ?? 0): routed click failed, using AXPress")
        Self.open(element)
    }

    /// Moves an item into the menu bar (right of the divider), the notch (between the dividers)
    /// or the always-hidden section (left of the always-hidden divider).
    func move(_ item: MenuBarItem, to section: MenuBarSection) async {
        guard isTrusted, item.isMovable, let id = item.windowID, section != item.section else { return }
        guard !isBusy, !isPressing else {
            lastError = "Another menu bar change is still running. Try again in a moment."
            return
        }
        isBusy = true
        lastError = nil
        defer { isBusy = false }
        let (target, side): (CGWindowID?, MenuBarEventRouter.Side) = switch section {
        case .menuBar: (dividerWindowID, .right)
        case .notch: item.section == .alwaysHidden ? (alwaysHiddenWindowID, .right) : (dividerWindowID, .left)
        case .alwaysHidden: (alwaysHiddenWindowID, .left)
        }
        var moved = false
        if let target { moved = await routedMove(id, appPID: item.pid, beside: target, side: side) }
        if !moved, target == dividerWindowID {
            // Fallback: a real ⌘-drag, which needs the item drawn right of the notch.
            moved = side == .left ? await tuck(id) : await keepVisible(id)
        }
        if !moved, lastError == nil {
            lastError = "Couldn't move \(item.displayName). macOS only lets an item be dragged while it's drawn in the menu bar."
        }
        Self.log.notice("move \(id) to \(String(describing: section), privacy: .public): \(moved ? "ok" : "failed", privacy: .public)")
        applyHiding()
        try? await Task.sleep(for: .milliseconds(300))
        await refresh()
    }

    /// Ice's window-routed move: works on undrawn items and leaves the cursor alone. The events
    /// go to the item's own app first (as Thaw does), then to the window's host process (as
    /// Ice does; Control Center on macOS 26).
    private func routedMove(_ id: CGWindowID, appPID: pid_t, beside targetID: CGWindowID,
                            side: MenuBarEventRouter.Side) async -> Bool {
        let all = Self.statusWindows()
        guard let window = all.first(where: { $0.id == id }), let targetWindow = all.first(where: { $0.id == targetID }) else { return false }
        for pid in appPID == window.pid ? [appPID] : [appPID, window.pid] {
            let sent = await MenuBarEventRouter.move(item: id, of: pid, beside: targetWindow, side: side)
            let after = Self.statusWindows()
            guard sent, let now = after.first(where: { $0.id == id })?.frame,
                  let target = after.first(where: { $0.id == targetID })?.frame else { continue }
            let placed = side == .left ? now.midX < target.midX : now.midX > target.midX
            Self.log.notice("route \(id) via pid \(pid): x \(Int(window.frame.minX)) -> \(Int(now.minX)), placed \(placed)")
            if placed { return true }
        }
        return false
    }

    private static var notchRange: ClosedRange<CGFloat>? {
        // Status items live on the primary display's menu bar (x = 0 is its left edge), so only
        // that display's notch matters: none when an external display is the main one.
        NSScreen.screens.first.map(NotchGeometry.forScreen).flatMap { $0.hasHardwareNotch ? $0 : nil }
            .map { $0.notchRect.minX...$0.notchRect.maxX }
    }

    private func windowsNow() -> (all: [StatusWindow], divider: StatusWindow?) {
        let all = Self.statusWindows()
        return (all, all.first { $0.id == dividerWindowID })
    }

    /// Shortens the divider so the item lands in a drawn spot. Returns whether it's now on screen.
    private func slideIntoView(_ id: CGWindowID, for purpose: MenuBarLayout.RevealPurpose) async -> Bool {
        let (all, dividerWindow) = windowsNow()
        guard let item = all.first(where: { $0.id == id }), let dividerWindow else {
            Self.log.notice("slide \(id): item found \(all.contains { $0.id == id }), divider found \(dividerWindow != nil)")
            return false
        }
        Self.log.notice("slide \(id): item x=\(Int(item.frame.minX)) w=\(Int(item.frame.width)), divider \(Int(dividerWindow.frame.minX))...\(Int(dividerWindow.frame.maxX))")
        if item.frame.minX >= 0, purpose == .press || !(Self.notchRange?.contains(item.frame.midX) ?? false) { return true }
        guard let length = MenuBarLayout.revealLength(for: purpose, itemMinX: item.frame.minX, itemWidth: item.frame.width,
                                                      dividerMinX: dividerWindow.frame.minX, dividerMaxX: dividerWindow.frame.maxX,
                                                      notch: Self.notchRange) else { return false }
        divider.length = length
        try? await Task.sleep(for: .milliseconds(300))
        let landed = Self.statusWindows().first { $0.id == id }?.frame.minX ?? -1
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
        let drawn = info?[kCGWindowIsOnscreen as String] as? Bool ?? false
        Self.log.notice("slide \(id): divider length \(Int(length)), item now at x=\(Int(landed)), drawn \(drawn)")
        return purpose == .press ? landed >= 0 : drawn
    }

    private func keepVisible(_ id: CGWindowID) async -> Bool {
        guard await bringWithinReach(id), await slideIntoView(id, for: .drag) else {
            lastError = "Couldn't reach \(items.first { $0.windowID == id }?.displayName ?? "that item") in the hidden section."
            return false
        }
        let (all, dividerWindow) = windowsNow()
        guard let item = all.first(where: { $0.id == id }), let dividerWindow else { return false }
        // Dropping on the divider's right half places the item after it.
        await Self.commandDrag(from: CGPoint(x: item.frame.midX, y: item.frame.midY),
                               to: CGPoint(x: dividerWindow.frame.maxX - 3, y: item.frame.midY))
        let after = windowsNow()
        guard let moved = after.all.first(where: { $0.id == id }), let divider = after.divider else { return false }
        Self.log.notice("keep \(id): item \(Int(moved.frame.minX))...\(Int(moved.frame.maxX)), divider \(Int(divider.frame.minX))...\(Int(divider.frame.maxX))")
        return moved.frame.midX > divider.frame.midX  // window padding makes edges overlap a few points
    }

    /// Only items drawn right of the notch can be dragged, so an item far back in the hidden
    /// section is out of reach. The hidden items between it and the divider are moved, one at a
    /// time, to its far side: they stay hidden, and it creeps toward the divider. Drops may land
    /// where nothing is drawn; only the dragged item has to be drawn.
    private func bringWithinReach(_ id: CGWindowID) async -> Bool {
        var failures = 0
        for _ in 0..<40 {
            divider.length = MenuBarLayout.minimumDividerLength
            try? await Task.sleep(for: .milliseconds(300))
            let (all, dividerWindow) = windowsNow()
            guard let target = all.first(where: { $0.id == id }), let dividerWindow,
                  let nearest = MenuBarLayout.nearestHidden(in: all, divider: dividerWindow) else {
                Self.log.notice("reach \(id): target found \(all.contains { $0.id == id }), divider found \(self.dividerWindowID.map { _ in true } ?? false)")
                return false
            }
            if nearest.id == id { return true }
            if MenuBarLayout.revealLength(for: .drag, itemMinX: target.frame.minX, itemWidth: target.frame.width,
                                          dividerMinX: dividerWindow.frame.minX, dividerMaxX: dividerWindow.frame.maxX,
                                          notch: Self.notchRange) != nil { return true }
            guard target.frame.minX >= 0 else {
                Self.log.notice("reach \(id): off screen at x=\(Int(target.frame.minX)), divider \(Int(dividerWindow.frame.minX))")
                return false
            }
            // Dropping on the target's left quarter places the dragged item before it.
            await Self.commandDrag(from: CGPoint(x: nearest.frame.midX, y: nearest.frame.midY),
                                   to: CGPoint(x: target.frame.minX + target.frame.width * 0.25, y: target.frame.midY))
            let after = Self.statusWindows()
            guard let movedFrame = after.first(where: { $0.id == nearest.id })?.frame,
                  let targetFrame = after.first(where: { $0.id == id })?.frame,
                  movedFrame.midX < targetFrame.midX else {
                // A real mouse moving mid-drag spoils it; one retry covers that.
                Self.log.notice("reach \(id): moving \(nearest.id) past it failed")
                failures += 1
                if failures > 1 { return false }
                continue
            }
            failures = 0
            Self.log.notice("reach \(id): moved \(nearest.id) behind it, now at x=\(Int(targetFrame.minX))")
        }
        return false
    }

    /// Stretches the divider until it starts just off the left edge: hidden items stay off-screen
    /// while its left half spans the bar, then the item is dropped onto that half (= before it).
    private func tuck(_ id: CGWindowID) async -> Bool {
        guard let start = windowsNow().divider else { return false }
        divider.length = start.frame.maxX + 10
        try? await Task.sleep(for: .milliseconds(300))
        let (all, dividerWindow) = windowsNow()
        guard let item = all.first(where: { $0.id == id }), let dividerWindow, item.frame.minX >= 0 else { return false }
        let drop = max(dividerWindow.frame.minX + dividerWindow.frame.width * 0.25, 12)
        await Self.commandDrag(from: CGPoint(x: item.frame.midX, y: item.frame.midY), to: CGPoint(x: drop, y: item.frame.midY))
        return Self.statusWindows().first { $0.id == id }.map { $0.frame.maxX <= dividerWindow.frame.maxX - dividerWindow.frame.width / 2 } ?? false
    }

    /// A real ⌘-drag through the HID event tap, with ⌘ actually held: on macOS 26 Control Center
    /// only rearranges items for a drag that hits a drawn item with the key down.
    private static func commandDrag(from start: CGPoint, to end: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        let restore = CGEvent(source: nil)?.location
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
        let commandDown = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: true)
        commandDown?.flags = .maskCommand
        commandDown?.post(tap: .cghidEventTap)
        mouse(.mouseMoved, start)
        try? await Task.sleep(for: .milliseconds(100))
        mouse(.leftMouseDown, start)
        try? await Task.sleep(for: .milliseconds(300))
        for step in 1...15 {
            let t = CGFloat(step) / 15
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y))
            try? await Task.sleep(for: .milliseconds(15))
        }
        mouse(.leftMouseUp, end)
        try? await Task.sleep(for: .milliseconds(100))
        CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(250))
        if let restore { CGWarpMouseCursorPosition(restore) }
    }

    private static func open(_ element: AXUIElement) {
        guard AXUIElementPerformAction(element, kAXPressAction as CFString) != .success,
              let frame = frame(of: element), frame.minX >= 0 else { return }  // off-screen: a real click would hit something else
        let restore = CGEvent(source: nil)?.location
        click(at: CGPoint(x: frame.midX, y: frame.midY))
        if let restore { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { CGWarpMouseCursorPosition(restore) } }
    }

    private static func pressEscape() {
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 0x35, keyDown: down)?.post(tap: .cghidEventTap) }
    }

    private static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}

/// NSStatusItem buttons need an Objective-C target.
private final class ClickTarget: NSObject {
    var action: () -> Void = {}
    @objc func fire() { action() }
}
