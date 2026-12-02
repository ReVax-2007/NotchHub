import AppKit

/// Borderless, non-activating overlay: clicking it never activates NotchHub, so the IDE or
/// terminal stays the active app. Without `.fullScreenAuxiliary` it is absent from full-screen
/// spaces, which keeps it out of full-screen video.
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true  // must precede `level`: setting it resets the level to .floating
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        isMovable = false
        isOpaque = false
        hasShadow = false  // the SwiftUI shape draws its own shadow
        backgroundColor = .clear
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        appearance = NSAppearance(named: .darkAqua)
    }

    /// AppKit keeps ordinary windows below the menu bar; the notch has to sit over it, flush
    /// with the top edge where the camera is.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    // Key only after a click inside, so digit shortcuts and the scratchpad can take typing.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
