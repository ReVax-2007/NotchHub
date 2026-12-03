import SwiftUI

enum NotchTab: Int, CaseIterable, Identifiable {
    case usage = 1, menuBar, apps, live

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .usage: "AI"
        case .menuBar: "Menu Bar"
        case .apps: "Apps"
        case .live: "Live"
        }
    }

    var symbol: String {
        switch self {
        case .usage: "gauge.with.dots.needle.67percent"
        case .menuBar: "menubar.rectangle"
        case .apps: "square.grid.2x2"
        case .live: "waveform"
        }
    }
}

extension Animation {
    static let notchSpring = Animation.spring(response: 0.32, dampingFraction: 0.78)
}

/// Per-screen UI state. Services are shared across screens; expansion is not.
@MainActor @Observable
final class NotchViewModel {
    /// Wide and shallow, like a band under the menu bar rather than a window.
    static let expandedSize = CGSize(width: 960, height: 280)
    static let earWidth: CGFloat = 30

    var isExpanded = false
    /// Opens on the menu bar items: surfacing what the notch hides is the main job.
    /// Change it with `select(_:)` so pages slide the right way.
    private(set) var tab: NotchTab = .menuBar
    /// Whether the last page change moved right (to a higher tab), for the slide direction.
    private(set) var movedForward = true
    /// A brief sideways shift when a swipe or arrow key runs past the first or last page.
    private(set) var edgeNudge: CGFloat = 0
    /// A file drag is over the top of the screen; hold the tray open until it ends.
    var isFileDragActive = false
    /// Opened with the shortcut: stays open without the mouse until Esc, the shortcut or a click outside.
    var openedByKeyboard = false
    /// Cursor is resting on the collapsed notch; it swells slightly before opening.
    var isHovering = false
    let geometry: NotchGeometry
    /// Shift from panel centre to notch centre (non-zero only when the panel was clamped).
    var horizontalOffset: CGFloat = 0

    @ObservationIgnored var expand: (NotchTab?) -> Void = { _ in }
    @ObservationIgnored var collapse: () -> Void = {}
    @ObservationIgnored var openSettings: () -> Void = {}

    init(geometry: NotchGeometry) {
        self.geometry = geometry
    }

    /// Shows a page. The slide direction is set before the page changes, in its own update, so
    /// the outgoing page leaves the right way too.
    func select(_ newTab: NotchTab, animated: Bool = true) {
        guard newTab != tab else { return }
        movedForward = newTab.rawValue > tab.rawValue
        guard animated else { tab = newTab; return }
        DispatchQueue.main.async { withAnimation(.notchSpring) { self.tab = newTab } }
    }

    /// The next or previous page, with a haptic tap on the trackpad. At either end the page
    /// bounces instead, so the swipe or key press doesn't feel ignored.
    func turnPage(forward: Bool) {
        if let next = neighbour(forward: forward) {
            select(next)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } else {
            withAnimation(.easeOut(duration: 0.08)) { edgeNudge = forward ? -14 : 14 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { self.edgeNudge = 0 }
            }
        }
    }

    /// The page next to the current one, or nil at either end.
    func neighbour(forward: Bool) -> NotchTab? {
        NotchTab(rawValue: tab.rawValue + (forward ? 1 : -1))
    }

    func collapsedSize(showsIndicators: Bool) -> CGSize {
        CGSize(width: geometry.notchRect.width + (showsIndicators ? Self.earWidth * 2 : 0) + (isHovering ? 12 : 0),
               height: geometry.notchRect.height + (isHovering ? 4 : 0))
    }
}

/// Turns a two-finger trackpad swipe into one page change. The first few points of movement
/// decide the axis: a horizontal swipe belongs to the notch, a vertical one to the list under
/// the pointer. Mouse wheels (no gesture phases) are left alone.
struct TabSwipe {
    enum Phase { case began, changed, ended, other }

    /// Movement before the axis is decided, and before a horizontal swipe turns the page.
    static let axisDistance: CGFloat = 6
    static let pageDistance: CGFloat = 36

    private var dx: CGFloat = 0
    private var dy: CGFloat = 0
    private var horizontal: Bool?
    private var turned = false

    /// True while a horizontal swipe is in progress, so its events (momentum included) should not
    /// reach the views underneath.
    private(set) var owns = false

    /// `fingerDX` is the fingers' movement, positive to the right. Returns +1 for the next page
    /// (fingers moving left, as when pushing a page away) or -1 for the previous one, once per swipe.
    mutating func feed(fingerDX: CGFloat, dy: CGFloat, phase: Phase, momentum: Bool) -> Int? {
        if momentum { return nil }
        switch phase {
        case .began:
            self = TabSwipe()
        case .ended, .other:
            horizontal = nil
            return nil
        case .changed:
            break
        }
        dx += fingerDX
        self.dy += dy
        if horizontal == nil, max(abs(dx), abs(self.dy)) >= Self.axisDistance {
            horizontal = abs(dx) > abs(self.dy) * 1.5
            owns = horizontal == true
        }
        guard horizontal == true, !turned, abs(dx) >= Self.pageDistance else { return nil }
        turned = true
        return dx < 0 ? 1 : -1
    }
}
