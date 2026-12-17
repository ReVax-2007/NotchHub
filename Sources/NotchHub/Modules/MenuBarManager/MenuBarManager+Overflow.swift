import AppKit
import ApplicationServices

/// macOS 27 draws the whole menu bar in MenuBarAgent. Status items have no windows any more, so
/// nothing can be moved or clicked by window id, and a stretched divider no longer pushes items
/// off-screen. Items that don't fit right of the notch fold behind macOS's own overflow arrow
/// instead. NotchHub's hidden section becomes that overflow: while the arrow is collapsed, the
/// stretched divider can't fit, so it and every item left of it stay folded away.
///
/// While the arrow is expanded every item is drawn (left of the notch), which is when they can
/// be listed, pressed and ⌘-dragged.
extension MenuBarManager {
    nonisolated static let usesMenuBarAgent = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0))
    nonisolated static let menuBarAgentBundle = "com.apple.MenuBarAgent"
    nonisolated static let overflowIdentifier = "menu-bar-overflow-indicator"
    /// The arrow can't keep anything hidden while it's expanded, so there's no always-hidden section.
    static var supportsAlwaysHidden: Bool { !usesMenuBarAgent }

    /// How far the divider stretches to hide. On macOS 27 it has to be wider than the free room
    /// right of the notch, so it and everything left of it fold behind the arrow, but not too
    /// wide. Measured on 27.2 with a 1512pt screen: 400–500pt works; from 600pt the arrow
    /// disappears and the folded items can't be reached; from 750pt the width is ignored.
    static var hidingLength: CGFloat {
        guard usesMenuBarAgent, let width = NSScreen.screens.first?.frame.width else { return 10_000 }
        return MenuBarLayout.overflowWallLength(screenWidth: width)
    }

    /// macOS's overflow arrow; nil when every item fits (or Accessibility isn't granted).
    nonisolated static func overflowButton() -> AXUIElement? {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: menuBarAgentBundle).first else { return nil }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar: AXUIElement = attribute(app, "AXExtrasMenuBar"),
              let children: [AXUIElement] = attribute(bar, kAXChildrenAttribute) else { return nil }
        return children.first { (attribute($0, kAXIdentifierAttribute) as String?)?.hasPrefix(overflowIdentifier) == true }
    }

    /// Presses the arrow if it isn't already in that state, and returns the state it was in (nil
    /// without an arrow). The bar takes about a third of a second to settle after a press.
    @discardableResult
    nonisolated static func setOverflow(expanded: Bool) -> Bool? {
        guard let button = overflowButton() else { return nil }
        let wasExpanded = (attribute(button, kAXIdentifierAttribute) as String?)?.hasSuffix("-expanded") ?? false
        if wasExpanded != expanded { AXUIElementPerformAction(button, kAXPressAction as CFString) }
        return wasExpanded
    }

    /// Measured on 27.2: a third of a second after a press the divider is still reported in the
    /// wrong place.
    nonisolated static let overflowSettleTime: Duration = .milliseconds(600)

    /// The item as of the last scan. Some items put live text in their title (a ping time, a
    /// clock), which changes their key between scans, so an app's only item is matched by app.
    func current(_ item: MenuBarItem) -> MenuBarItem? {
        if let same = items.first(where: { $0.key == item.key }) { return same }
        let fromApp = items.filter { $0.pid == item.pid }
        return fromApp.count == 1 ? fromApp[0] : nil
    }

    /// An item folded behind the arrow has no usable element until the arrow is expanded: expand
    /// it, press the item through Accessibility, and fold it away again once the menu closes.
    func pressWithOverflow(_ item: MenuBarItem) async {
        // Stretched, the divider fills the expanded overflow and the item isn't drawn.
        Self.setOverflow(expanded: true)
        divider.length = NSStatusItem.variableLength
        try? await Task.sleep(for: Self.overflowSettleTime)
        await refresh()
        guard let fresh = current(item), let element = elements[fresh.id] else {
            lastError = "\(item.displayName) isn't in the menu bar anymore."
            applyHiding()
            return
        }
        Self.open(element)
        await waitForMenuToClose(ownedBy: fresh.pid)
        Self.log.notice("press \(fresh.displayName, privacy: .public): menu closed")
        applyHiding()
    }

    /// A real ⌘-drag, with the arrow expanded so the item is drawn and the divider at its natural
    /// width so it's a drop target. Returns whether the item ended up in `section`. A drag that
    /// doesn't take is tried once more, slowly: a busy menu bar can miss a quick pick-up.
    func dragWithOverflow(_ item: MenuBarItem, to section: MenuBarSection) async -> Bool {
        guard section != .alwaysHidden else {
            lastError = "macOS 27 doesn't let apps keep items always hidden. Tuck it into the notch instead."
            return false
        }
        for slow in [false, true] {
            Self.setOverflow(expanded: true)
            divider.length = NSStatusItem.variableLength
            try? await Task.sleep(for: Self.overflowSettleTime)
            await refresh()
            guard let start = current(item), let dividerFrame else {
                Self.log.notice("drag \(item.displayName, privacy: .public): item or divider not drawn")
                return false
            }
            if start.section == section { return true }
            let arrow = Self.overflowButton().flatMap { Self.frame(of: $0) }
            let target = MenuBarLayout.overflowDropPoint(for: section, divider: dividerFrame, arrowMaxX: arrow?.maxX,
                                                         others: items.filter { $0.isMovable && $0.id != start.id }.map(\.frame))
            Self.log.notice("""
                drag \(start.displayName, privacy: .public)\(slow ? " (slow)" : "", privacy: .public): \
                item \(Self.describe(start.frame), privacy: .public), divider \(Self.describe(dividerFrame), privacy: .public), \
                arrow \(arrow.map(Self.describe) ?? "none", privacy: .public), drop x=\(Int(target.x)) y=\(Int(target.y))
                """)
            await Self.commandDrag(from: CGPoint(x: start.frame.midX, y: start.frame.midY), to: target, slow: slow)
            // MenuBarAgent takes a moment to lay the bar out again, and the item can be missing
            // from the tree until it has.
            for _ in 0..<4 {
                try? await Task.sleep(for: .milliseconds(300))
                await refresh()
                if current(item)?.section == section { return true }
            }
            Self.log.notice("""
                drag \(start.displayName, privacy: .public): now \(self.current(item).map { Self.describe($0.frame) } ?? "not listed", privacy: .public), \
                divider \(self.dividerFrame.map(Self.describe) ?? "not listed", privacy: .public)
                """)
        }
        return false
    }

    nonisolated static func describe(_ frame: CGRect) -> String {
        "x=\(Int(frame.minX))…\(Int(frame.maxX)) y=\(Int(frame.minY))"
    }
}

extension MenuBarLayout {
    static func overflowWallLength(screenWidth: CGFloat) -> CGFloat { (screenWidth * 0.3).rounded(.down) }

    /// Where to drop an item on macOS 27 (arrow expanded). Into the notch: on the divider's left
    /// quarter, which places it before the divider. Into the menu bar: on the right quarter of the
    /// leftmost item drawn right of both the arrow and the divider, which places it after that
    /// item. macOS fills the bar from the right, so a spot before that item would be the first to
    /// fold away again. With nothing drawn there, on the divider's right edge.
    static func overflowDropPoint(for section: MenuBarSection, divider: CGRect, arrowMaxX: CGFloat?,
                                  others: [CGRect]) -> CGPoint {
        if section != .menuBar { return CGPoint(x: divider.minX + min(divider.width, 40) * 0.25, y: divider.midY) }
        let edge = max(arrowMaxX ?? 0, divider.maxX - 3)
        let firstShown = others.filter { $0.minX >= edge }.min { $0.minX < $1.minX }
        return firstShown.map { CGPoint(x: $0.maxX - $0.width * 0.25, y: $0.midY) }
            ?? CGPoint(x: divider.maxX - 3, y: divider.midY)
    }
}

#if DEBUG
extension MenuBarManager {
    /// Recreates layouts seen on other Macs: ⌘-drags the divider (arrow expanded) to `x`.
    func debugDragDivider(to x: CGFloat, slow: Bool = false) async {
        Self.setOverflow(expanded: true)
        divider.length = NSStatusItem.variableLength
        try? await Task.sleep(for: Self.overflowSettleTime)
        await refresh()
        guard let frame = dividerFrame else { return }
        await Self.commandDrag(from: CGPoint(x: frame.midX, y: frame.midY), to: CGPoint(x: x, y: frame.midY), slow: slow)
        try? await Task.sleep(for: .milliseconds(600))
        applyHiding()
        await refresh()
        let arrow = Self.overflowButton().flatMap { Self.frame(of: $0) }
        Self.log.notice("debug divider dragged from x=\(Int(frame.minX)) to \(Int(x)); now \(self.dividerFrame.map { "x=\(Int($0.minX))" } ?? "-", privacy: .public) arrow \(arrow.map { "x=\(Int($0.minX))" } ?? "-", privacy: .public)")
    }
}
#endif
