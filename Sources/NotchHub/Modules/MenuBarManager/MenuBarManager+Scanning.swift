import AppKit
import ApplicationServices
import OSLog
import ScreenCaptureKit

/// Finding status items: Accessibility for what exists, the window list for where they are,
/// ScreenCaptureKit for what they look like.
extension MenuBarManager {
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

    func scan() async {
        isTrusted = AXIsProcessTrusted()
        canCaptureScreen = CGPreflightScreenCaptureAccess()
        guard isTrusted else {
            Self.log.notice("scan skipped: Accessibility not granted")
            return
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let notch = Self.notchRange

        // macOS 27: items have no windows, and items folded behind the overflow arrow aren't in
        // the Accessibility tree until it's expanded. MenuBarAgent's own children are Apple's
        // fixed items (clock, Control Center…) and the arrow, none of which can be moved.
        let agent = Self.usesMenuBarAgent
        var refold = false
        let dividerLength = divider.length
        if agent {
            refold = Self.setOverflow(expanded: true) == false
            // Stretched, the divider is drawn in the expanded overflow too, filling the room the
            // folded items need. Short, every item is drawn; it goes back before the arrow folds.
            divider.length = NSStatusItem.variableLength
            try? await Task.sleep(for: Self.overflowSettleTime)
        }
        let windows = agent ? [] : Self.statusWindows()
        self.windows = windows
        // Every app may own status items whoever hosts their windows, so ask each one over AX.
        let pids = Set(NSWorkspace.shared.runningApplications
            .filter { !agent || $0.bundleIdentifier != Self.menuBarAgentBundle }.map(\.processIdentifier))
        var scanned = await Task.detached { Self.scanAccessibility(pids: pids) }.value
        let overflowMinX = agent ? Self.overflowButton().flatMap { Self.frame(of: $0) }?.minX : nil
        if agent { divider.length = dividerLength }
        if refold { Self.setOverflow(expanded: false) }
        // MenuBarAgent parks items it doesn't draw below the menu bar.
        if agent { scanned = scanned.filter { $0.frame.minY < Self.menuBarHeight } }
        let images = canCaptureScreen ? await Self.capture(windowIDs: windows.map(\.id)) : [:]

        dividerFrame = scanned.first { $0.pid == ownPID && $0.title == Self.dividerTitle }?.frame
        dividerWindowID = dividerFrame.flatMap { MenuBarLayout.matchWindow(frame: $0, in: windows) }?.id ?? dividerWindowID
        alwaysHiddenFrame = agent ? nil : scanned.first { $0.pid == ownPID && $0.title == Self.alwaysHiddenTitle }?.frame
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
                                                   alwaysHiddenMinX: alwaysHiddenFrame?.minX, overflowMinX: overflowMinX),
                isMovable: !s.identifier.hasPrefix("com.apple.menuextra.clock")
                    && !s.identifier.hasPrefix("com.apple.menuextra.controlcenter"),
                isSystem: isSystem)
        }
        .sorted { $0.frame.minX < $1.frame.minX }
        elements = newElements
        Self.log.notice("scan: \(self.items.count) items from \(siblings.count) apps, \(images.count) images, divider \(self.dividerFrame.map { "x=\(Int($0.minX))" } ?? "not found", privacy: .public)\(agent ? ", arrow \(overflowMinX.map { "x=\(Int($0))" } ?? "none")" : "", privacy: .public)")
    }

    /// Taller than any menu bar, notched or not.
    nonisolated static let menuBarHeight: CGFloat = 60

    /// Status-item windows sit on `kCGStatusWindowLevel`.
    static func statusWindows() -> [StatusWindow] {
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

    /// A pop-up menu from any app (or only `pid`'s) is on screen: its window sits on the pop-up
    /// menu level.
    static func isAnyMenuOpen(ownedBy pid: pid_t? = nil) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains {
            $0[kCGWindowLayer as String] as? Int == menuLevel && (pid == nil || $0[kCGWindowOwnerPID as String] as? pid_t == pid)
        }
    }

    struct ScannedItem: @unchecked Sendable {
        let element: AXUIElement
        let pid: pid_t
        let index: Int
        let title: String
        let identifier: String
        let frame: CGRect
    }

    /// Reads each app's `AXExtrasMenuBar` children. Runs off the main thread (which also lets
    /// NotchHub answer AX queries about its own divider); a hung app gets a short timeout.
    nonisolated static func scanAccessibility(pids: Set<pid_t>) -> [ScannedItem] {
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

    nonisolated static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        guard let posValue: AXValue = attribute(element, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue, .cgPoint, &origin)
        AXValueGetValue(sizeValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    /// Captures each status window, including ones pushed off-screen. Needs Screen Recording.
    static func capture(windowIDs: [CGWindowID]) async -> [CGWindowID: CGImage] {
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

}
