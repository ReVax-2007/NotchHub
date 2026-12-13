import CoreGraphics
import Foundation

/// A status-item window from `CGWindowListCopyWindowInfo` (layer `kCGStatusWindowLevel`).
struct StatusWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    /// Global coordinates, origin top-left (Quartz).
    let frame: CGRect
}

enum MenuBarPlacement: Equatable {
    case visible, hidden, behindNotch, alwaysHidden
}

/// Where the user can put an item: the normal menu bar, the notch (hidden section), or the
/// always-hidden section that stays out of the menu bar even while hidden items are shown.
enum MenuBarSection: String, Equatable, Codable {
    case menuBar, notch, alwaysHidden
}

/// Saved arrangements of the menu bar ("Presenting": everything tucked but the clock), by name.
enum MenuBarLayouts {
    typealias Layout = [String: MenuBarSection]
    private static let storeKey = "menuBarLayouts"

    static func load(_ defaults: UserDefaults = .standard) -> [String: Layout] {
        guard let data = defaults.data(forKey: storeKey) else { return [:] }
        return (try? JSONDecoder().decode([String: Layout].self, from: data)) ?? [:]
    }

    static func save(_ layouts: [String: Layout], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(layouts), forKey: storeKey)
    }

    static func snapshot(_ items: [MenuBarItem]) -> Layout {
        Dictionary(items.filter(\.isMovable).map { ($0.key, $0.section) }, uniquingKeysWith: { first, _ in first })
    }

    /// The moves that turn `items` into `layout`, in a stable order.
    static func moves(to layout: Layout, from items: [MenuBarItem]) -> [(key: String, section: MenuBarSection)] {
        items.filter(\.isMovable).compactMap { item in
            guard let wanted = layout[item.key], wanted != item.section else { return nil }
            return (item.key, wanted)
        }
    }
}

enum MenuBarLayout {
    /// Items left of NotchHub's divider are the hidden section; items under the notch are
    /// covered by hardware. X coordinates are the same in AppKit and Quartz space.
    /// `overflowMinX` is macOS 27's overflow arrow, read while it's expanded (with the divider at
    /// its natural width): an item is drawn once the arrow collapses only if it's right of the
    /// arrow, and right of the divider, whose stretch then folds everything left of it.
    static func placement(minX: CGFloat, maxX: CGFloat, dividerMinX: CGFloat?,
                          notch: ClosedRange<CGFloat>?, alwaysHiddenMinX: CGFloat? = nil,
                          overflowMinX: CGFloat? = nil) -> MenuBarPlacement {
        if let alwaysHiddenMinX, maxX <= alwaysHiddenMinX { return .alwaysHidden }
        if let overflowMinX {
            // Frames overlap the divider by a few points of padding, so compare centres.
            if let dividerMinX, (minX + maxX) / 2 < dividerMinX { return .hidden }
            return minX >= overflowMinX ? .visible : .hidden
        }
        if maxX <= 0 { return .hidden }  // pushed off the left edge of the display
        if let dividerMinX, maxX <= dividerMinX { return .hidden }
        if let notch, maxX > notch.lowerBound, minX < notch.upperBound { return .behindNotch }
        return .visible
    }

    /// AX elements carry no window id, and since macOS 26 hosts every status item in Control
    /// Center the window owner says nothing either. Pair them by position: the window must
    /// contain the item's centre and be about its size (windows add a few points of padding).
    static func matchWindow(frame: CGRect, in windows: [StatusWindow]) -> StatusWindow? {
        let tolerance = max(20, frame.width * 0.6)
        return windows
            .filter { $0.frame.minX <= frame.midX && frame.midX <= $0.frame.maxX
                && abs($0.frame.width - frame.width) <= tolerance }
            .min { abs($0.frame.midX - frame.midX) < abs($1.frame.midX - frame.midX) }
    }
}

extension MenuBarLayout {
    static let minimumDividerLength: CGFloat = 20

    /// The hidden item right next to the divider, on the divider's display.
    static func nearestHidden(in windows: [StatusWindow], divider: StatusWindow) -> StatusWindow? {
        windows.filter {
            $0.id != divider.id && $0.frame.width > 0 && abs($0.frame.minY - divider.frame.minY) < 2
                && $0.frame.midX < divider.frame.minX
        }.max { $0.frame.maxX < $1.frame.maxX }
    }

    enum RevealPurpose {
        /// Opening the item's menu over Accessibility: any on-screen position works, drawn or not.
        case press
        /// ⌘-dragging the item: macOS must be drawing it, which on a notched Mac means right of
        /// the camera notch.
        case drag
    }

    /// While hiding, shortening the divider slides everything left of it rightward by the same
    /// amount. Returns the divider length that brings one hidden item where `purpose` needs it,
    /// or nil when it is too far from the divider.
    ///
    /// For `.press` on a notched Mac, the divider's left edge is parked at the notch's right edge:
    /// the item and every hidden item between it and the divider then sit left of the notch,
    /// where macOS draws nothing, so the menu opens without icons flashing into the bar.
    static func revealLength(for purpose: RevealPurpose, itemMinX: CGFloat, itemWidth: CGFloat,
                             dividerMinX: CGFloat, dividerMaxX: CGFloat, notch: ClosedRange<CGFloat>?) -> CGFloat? {
        let gap = dividerMinX - itemMinX
        func landing(_ length: CGFloat) -> CGFloat { dividerMaxX - length - gap }

        switch purpose {
        case .press:
            if let notch {
                let parked = dividerMaxX - notch.upperBound - 2
                if parked >= minimumDividerLength, landing(parked) >= 0 { return parked }
            }
            // Bring it as close to the divider as needed to be on screen at all.
            let length = notch == nil ? minimumDividerLength : dividerMaxX - gap - 4
            return length >= minimumDividerLength && landing(length) >= 0 ? length : nil
        case .drag:
            let length = minimumDividerLength
            let drawnFrom = (notch?.upperBound ?? 0) + 2
            return landing(length) >= drawnFrom ? length : nil
        }
    }
}

enum MenuBarNaming {
    /// Third-party items are named after their app; an app with several items, and Apple's
    /// Control Center modules, use the item's own title ("Wi‑Fi, connected" → "Wi‑Fi").
    static func displayName(appName: String, title: String, siblings: Int, isSystem: Bool) -> String {
        let short = title.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if (isSystem || siblings > 1), !short.isEmpty { return short }
        return appName
    }

    private static let symbols: [(String, String)] = [
        ("wi-fi", "wifi"), ("wi‑fi", "wifi"), ("wifi", "wifi"), ("battery", "battery.75percent"),
        ("bluetooth", "dot.radiowaves.left.and.right"), ("focus", "moon.fill"), ("sound", "speaker.wave.2.fill"),
        ("volume", "speaker.wave.2.fill"), ("display", "sun.max.fill"), ("now playing", "play.circle.fill"),
        ("screen mirroring", "rectangle.on.rectangle"), ("clock", "clock.fill"), ("control center", "switch.2"),
        ("spotlight", "magnifyingglass"), ("siri", "mic.fill"), ("user", "person.crop.circle.fill"),
        ("keyboard", "keyboard"), ("input", "keyboard"), ("time machine", "clock.arrow.circlepath"),
        ("vpn", "network.badge.shield.half.filled"), ("weather", "cloud.sun.fill"),
        ("stage manager", "rectangle.stack.fill"), ("accessibility", "accessibility"), ("airdrop", "airplayaudio"),
    ]

    static func symbol(forSystemTitle title: String) -> String {
        let lower = title.lowercased()
        return symbols.first { lower.contains($0.0) }?.1 ?? "circle.grid.2x2.fill"
    }
}

/// Arrow-key movement through the grid's sections, which each start a new row.
enum GridNavigation {
    enum Direction { case left, right, up, down }

    static func step(_ sections: [[String]], from id: String?, _ direction: Direction, columns: Int) -> String? {
        let flat = sections.flatMap { $0 }
        guard let id, let section = sections.firstIndex(where: { $0.contains(id) }),
              let index = sections[section].firstIndex(of: id), let position = flat.firstIndex(of: id) else { return flat.first }
        let column = index % columns
        /// The item in `column` of a row, or the row's last item when the row is shorter.
        func pick(_ s: Int, row: Int) -> String {
            let items = sections[s]
            let start = row * columns
            return items[min(start + column, min(start + columns, items.count) - 1)]
        }
        switch direction {
        case .left: return flat[max(position - 1, 0)]
        case .right: return flat[min(position + 1, flat.count - 1)]
        case .down:
            let row = index / columns
            if (row + 1) * columns < sections[section].count { return pick(section, row: row + 1) }
            guard let next = sections.indices.dropFirst(section + 1).first(where: { !sections[$0].isEmpty }) else { return id }
            return pick(next, row: 0)
        case .up:
            let row = index / columns
            if row > 0 { return pick(section, row: row - 1) }
            guard let previous = sections.indices.prefix(section).last(where: { !sections[$0].isEmpty }) else { return id }
            return pick(previous, row: (sections[previous].count - 1) / columns)
        }
    }
}
