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
    var tab: NotchTab = .menuBar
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

    func collapsedSize(showsIndicators: Bool) -> CGSize {
        CGSize(width: geometry.notchRect.width + (showsIndicators ? Self.earWidth * 2 : 0) + (isHovering ? 12 : 0),
               height: geometry.notchRect.height + (isHovering ? 4 : 0))
    }
}
