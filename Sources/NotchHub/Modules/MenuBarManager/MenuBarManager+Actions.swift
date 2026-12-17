import AppKit
import ApplicationServices
import OSLog
import ScreenCaptureKit

/// Opening and moving items: routed events first, real ⌘-drags as the fallback.
extension MenuBarManager {
    // MARK: Actions

    /// Puts the divider next to Control Center so every other item falls into the hidden section,
    /// then hides it: menu bar items only appear in the notch from then on.
    ///
    /// The divider is recreated with macOS's "preferred position" default (points from the right
    /// edge) rather than ⌘-dragged: on a crowded notched bar the divider is often one of the
    /// items macOS can't draw, so there is nothing on screen to drag.
    ///
    /// Some Macs don't honour the preferred position, so the divider stays put and nothing hides.
    /// Whatever is still in the menu bar afterwards is then moved one item at a time, the way
    /// "Tuck into Notch" moves a single item. macOS 27 ignores the preferred position altogether,
    /// so there every item is moved that way.
    func tuckAllIntoNotch() async {
        guard !isBusy, !isPressing else { return }
        lastError = nil
        isBusy = true
        if !Self.usesMenuBarAgent {
            NSStatusBar.system.removeStatusItem(divider)
            UserDefaults.standard.set(1.0, forKey: "NSStatusItem Preferred Position \(Self.dividerName)")
            divider = Self.makeDivider()
        }
        setHiding(true)
        try? await Task.sleep(for: .milliseconds(500))
        await refresh()
        isBusy = false

        Self.log.notice("tuck all: \(self.tuckableCount, privacy: .public) items still visible after moving the divider")
        // Rescanned after every move: on macOS 27 each tucked item frees room, and the next item
        // folded behind the overflow arrow may move into the menu bar. Capped in case one won't go.
        var tried: Set<String> = []
        while let item = items.first(where: { $0.isMovable && $0.placement == .visible && !tried.contains($0.key) }) {
            tried.insert(item.key)
            await move(item, to: .notch)
            if lastError != nil { break }
        }
        let remaining = tuckableCount
        Self.log.notice("tuck all: \(remaining, privacy: .public) items still visible at the end")
        if remaining == 0 {
            UserDefaults.standard.set(true, forKey: SettingsKey.menuBarTucked)
        } else if lastError == nil {
            lastError = "Couldn't tuck \(remaining) item\(remaining == 1 ? "" : "s"). Right-click one and choose Tuck into Notch to try it alone."
        }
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
        if Self.usesMenuBarAgent { return await pressWithOverflow(item) }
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
        await waitForMenuToClose()
        applyHiding()
    }

    /// Some apps take about a second to show their menu; re-hiding before it appears would pull
    /// the item out from under it. Any app's menu counts, so the wait is capped in case one stays
    /// open for good. With `pid`, only that app's menus count: on macOS 27 the overflow arrow
    /// briefly puts up a window on the same level.
    func waitForMenuToClose(ownedBy pid: pid_t? = nil) async {
        let clicked = Date()
        while !Self.isAnyMenuOpen(ownedBy: pid), Date().timeIntervalSince(clicked) < 1.5 { try? await Task.sleep(for: .milliseconds(100)) }
        let deadline = Date().addingTimeInterval(60)
        while Self.isAnyMenuOpen(ownedBy: pid), Date() < deadline { try? await Task.sleep(for: .milliseconds(300)) }
    }

    /// Ice's routed click: events addressed to the item's window, so the cursor stays put and an
    /// undrawn item still gets it. Accessibility's press is the fallback.
    func click(_ item: MenuBarItem, element: AXUIElement) async {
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
        guard isTrusted, item.isMovable, section != item.section, Self.usesMenuBarAgent || item.windowID != nil else { return }
        guard !isBusy, !isPressing else {
            lastError = "Another menu bar change is still running. Try again in a moment."
            return
        }
        isBusy = true
        lastError = nil
        defer { isBusy = false }
        let moved = if Self.usesMenuBarAgent { await dragWithOverflow(item, to: section) } else { await windowMove(item, to: section) }
        if !moved, lastError == nil {
            lastError = "Couldn't move \(item.displayName). macOS only lets an item be dragged while it's drawn in the menu bar."
        }
        Self.log.notice("move \(item.displayName, privacy: .public) to \(String(describing: section), privacy: .public): \(moved ? "ok" : "failed", privacy: .public)")
        applyHiding()
        try? await Task.sleep(for: .milliseconds(300))
        await refresh()
    }

    /// macOS 26 and earlier: a routed move to the item's window, then a real ⌘-drag.
    private func windowMove(_ item: MenuBarItem, to section: MenuBarSection) async -> Bool {
        guard let id = item.windowID else { return false }
        let (target, side): (CGWindowID?, MenuBarEventRouter.Side) = switch section {
        case .menuBar: (dividerWindowID, .right)
        case .notch: item.section == .alwaysHidden ? (alwaysHiddenWindowID, .right) : (dividerWindowID, .left)
        case .alwaysHidden: (alwaysHiddenWindowID, .left)
        }
        var moved = false
        if let target { moved = await routedMove(id, appPID: item.pid, beside: target, side: side) }
        if !moved, target == dividerWindowID {
            // Fallback: a real ⌘-drag, which needs the item drawn right of the notch. Counted so
            // it can be deleted once routed moves are known never to need it.
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: SettingsKey.menuBarDragFallbacks) + 1,
                                      forKey: SettingsKey.menuBarDragFallbacks)
            Self.log.notice("routed move failed for \(item.displayName, privacy: .public); using the drag fallback")
            moved = side == .left ? await tuck(id) : await keepVisible(id)
        }
        return moved
    }

    /// Ice's window-routed move: works on undrawn items and leaves the cursor alone. The events
    /// go to the item's own app first (as Thaw does), then to the window's host process (as
    /// Ice does; Control Center on macOS 26).
    func routedMove(_ id: CGWindowID, appPID: pid_t, beside targetID: CGWindowID,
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

    static var notchRange: ClosedRange<CGFloat>? {
        // Status items live on the primary display's menu bar (x = 0 is its left edge), so only
        // that display's notch matters: none when an external display is the main one.
        NSScreen.screens.first.map(NotchGeometry.forScreen).flatMap { $0.hasHardwareNotch ? $0 : nil }
            .map { $0.notchRect.minX...$0.notchRect.maxX }
    }

    func windowsNow() -> (all: [StatusWindow], divider: StatusWindow?) {
        let all = Self.statusWindows()
        return (all, all.first { $0.id == dividerWindowID })
    }

    /// Shortens the divider so the item lands in a drawn spot. Returns whether it's now on screen.
    func slideIntoView(_ id: CGWindowID, for purpose: MenuBarLayout.RevealPurpose) async -> Bool {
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

    func keepVisible(_ id: CGWindowID) async -> Bool {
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
    func bringWithinReach(_ id: CGWindowID) async -> Bool {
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
    func tuck(_ id: CGWindowID) async -> Bool {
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
    /// `slow` holds the item longer before moving it, moves in smaller steps and waits before
    /// letting go, for a menu bar that's slow to pick the item up.
    static func commandDrag(from start: CGPoint, to end: CGPoint, slow: Bool = false) async {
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
        try? await Task.sleep(for: .milliseconds(slow ? 700 : 300))
        let steps = slow ? 40 : 15
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y))
            try? await Task.sleep(for: .milliseconds(slow ? 25 : 15))
        }
        if slow { try? await Task.sleep(for: .milliseconds(300)) }
        mouse(.leftMouseUp, end)
        try? await Task.sleep(for: .milliseconds(100))
        CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: false)?.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(250))
        if let restore { CGWarpMouseCursorPosition(restore) }
    }

    static func open(_ element: AXUIElement) {
        // macOS 27: an app showing its menu often doesn't reply until the menu closes, so
        // "cannot complete" means the press arrived, and clicking again would close the menu. The
        // short timeout keeps NotchHub from waiting on that reply. Earlier versions keep the
        // default timeout and the click fallback.
        let agent = usesMenuBarAgent
        if agent { AXUIElementSetMessagingTimeout(element, 0.3) }
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard result != .success, !(agent && result == .cannotComplete),
              let frame = frame(of: element), frame.minX >= 0 else { return }  // off-screen: a real click would hit something else
        let restore = CGEvent(source: nil)?.location
        click(at: CGPoint(x: frame.midX, y: frame.midY))
        if let restore { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { CGWarpMouseCursorPosition(restore) } }
    }

    static func pressEscape() {
        for down in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 0x35, keyDown: down)?.post(tap: .cghidEventTap) }
    }

    static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}
