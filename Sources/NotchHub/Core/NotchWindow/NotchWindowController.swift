import AppKit
import SwiftUI

/// Owns one screen's panel and decides when it opens: hover dwell, click, a file dragged to the
/// top edge, Esc and digit keys. The panel's frame is fixed; only SwiftUI state animates.
@MainActor
final class NotchWindowController {
    let model: NotchViewModel
    private let panel: NotchPanel
    private let screen: NSScreen
    private let services: AppServices
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var hoverWork: DispatchWorkItem?
    private var pollTimer: Timer?
    private var dragChangeCount = NSPasteboard(name: .drag).changeCount
    private var openMenus = 0
    private var swipe = SwipeTracker()
    /// Where the pointer was when the current swipe began: it decides what the swipe does.
    private var swipeStart: CGPoint?

    /// Identity plus geometry: the panel is built for one exact frame and notch.
    let screenKey: String

    static func key(for screen: NSScreen) -> String {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        return "\(id) \(NSStringFromRect(screen.frame)) \(screen.safeAreaInsets.top)"
    }

    init(screen: NSScreen, services: AppServices, openSettings: @escaping () -> Void) {
        self.screen = screen
        screenKey = Self.key(for: screen)
        self.services = services
        model = NotchViewModel(geometry: .forScreen(screen))
        let frame = model.geometry.panelFrame(contentSize: NotchViewModel.expandedSize, screenFrame: screen.frame)
        model.horizontalOffset = model.geometry.notchRect.midX - frame.midX
        panel = NotchPanel(contentRect: frame)

        let host = NSHostingView(rootView: NotchRootView(model: model).withServices(services))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.setFrameOrigin(frame.origin)  // re-assert after any AppKit adjustment
        panel.orderFrontRegardless()

        model.expand = { [weak self] tab in self?.expand(tab: tab) }
        model.collapse = { [weak self] in self?.collapse() }
        model.openSettings = openSettings
        installMonitors()
        observeMenuBarMoves()
    }

    /// Moving menu bar items means synthetic ⌘-drags across the bar, and the open tray covers
    /// part of it. The panel lets clicks through and stays as it is until the moves finish.
    private func observeMenuBarMoves() {
        withObservationTracking { _ = services.menuBar.isBusy } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.services.menuBar.isBusy {
                        self.panel.ignoresMouseEvents = true
                    } else {
                        self.updateHover(at: NSEvent.mouseLocation)
                    }
                    self.observeMenuBarMoves()
                }
            }
        }
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        observers.forEach(NotificationCenter.default.removeObserver)
        pollTimer?.invalidate()
        panel.orderOut(nil)
        panel.close()
    }

    // MARK: Hit areas (screen coordinates)

    private var collapsedRect: CGRect {
        let size = model.collapsedSize(showsIndicators: services.showsIndicators)
        // Slack below the notch, and above it: the cursor pins to the screen's top edge when pushed
        // into the camera, and CGRect.contains excludes maxY.
        return model.geometry.screenRect(forShapeSize: CGSize(width: size.width, height: size.height + 4))
            .insetBy(dx: 0, dy: -2)
    }

    /// The closed notch's left ear while it holds a meeting's Join button. Hovering there doesn't
    /// open the tray, so the button can be clicked.
    private var joinEarRect: CGRect? {
        guard !model.isExpanded, services.calendar.joinable != nil else { return nil }
        let rect = collapsedRect
        return CGRect(x: rect.minX, y: rect.minY, width: NotchViewModel.earWidth + 6, height: rect.height)
    }

    private var expandedRect: CGRect {
        model.geometry.screenRect(forShapeSize: NotchViewModel.expandedSize).insetBy(dx: -8, dy: -8)
    }

    /// Where dropping a dragged file opens the shelf: the top strip around the notch.
    private var dropZone: CGRect {
        let n = model.geometry.notchRect
        return CGRect(x: n.midX - 260, y: screen.frame.maxY - 48, width: 520, height: 48)
    }

    // MARK: Events

    private func installMonitors() {
        let mouse: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mouse, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handleMouse(e) }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mouse, handler: { [weak self] e in
            MainActor.assumeIsolated { self?.handleMouse(e) }
            return e
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            let code = e.keyCode, chars = e.charactersIgnoringModifiers, flags = e.modifierFlags
            let consumed = MainActor.assumeIsolated { self?.handleKey(code: code, characters: chars, flags: flags) ?? false }
            return consumed ? nil : e
        }) { monitors.append(m) }
        // Two-finger swipes over the open tray turn its pages.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in
            let consumed = MainActor.assumeIsolated { self?.handleScroll(e) ?? false }
            return consumed ? nil : e
        }) { monitors.append(m) }
        // Esc while hovering (panel not key). Delivered only once Accessibility is granted.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard e.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.collapse() }
        }) { monitors.append(m) }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.openMenus += 1 }
        })
        observers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self.map { $0.openMenus = max($0.openMenus - 1, 0) } }
        })
    }

    private func handleMouse(_ event: NSEvent) {
        let point = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            if model.openedByKeyboard, model.isExpanded, !expandedRect.contains(point) { collapse() }
        case .leftMouseDragged:
            let drag = NSPasteboard(name: .drag)
            let isFileDrag = drag.changeCount != dragChangeCount && (drag.types?.contains(.fileURL) ?? false)
            if isFileDrag, !model.isFileDragActive, dropZone.contains(point) {
                model.isFileDragActive = true
                expand(tab: .apps)
            }
        case .leftMouseUp:
            if model.isFileDragActive {
                model.isFileDragActive = false
                dragChangeCount = NSPasteboard(name: .drag).changeCount
            }
        default:
            break
        }
        updateHover(at: point)
    }

    private func updateHover(at point: CGPoint) {
        if services.menuBar.isBusy {
            panel.ignoresMouseEvents = true
            return
        }
        let inside = model.isExpanded ? expandedRect.contains(point) : collapsedRect.contains(point)
        panel.ignoresMouseEvents = !inside
        let hovering = inside && !model.isExpanded
        if model.isHovering != hovering {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { model.isHovering = hovering }
        }
        if inside, joinEarRect?.contains(point) == true {
            hoverWork?.cancel()
            hoverWork = nil
        } else if inside {
            guard !model.isExpanded, hoverWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                let point = NSEvent.mouseLocation
                guard let self, self.collapsedRect.contains(point), self.joinEarRect?.contains(point) != true else { return }
                self.expand(tab: nil)
            }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + UsageSettings.hoverDelay, execute: work)
        } else {
            hoverWork?.cancel()
            hoverWork = nil
            if model.isExpanded, !model.isFileDragActive, !model.openedByKeyboard, openMenus == 0 { collapse() }
        }
    }

    /// Two-finger swipes, decided by where the swipe began:
    /// - on the notch itself, open or closed, while something plays: left for the next track,
    ///   right for the previous one;
    /// - anywhere else on the open tray: left and right turn the page;
    /// - up over the tray's top band closes it, and down on the closed notch opens it.
    /// Returns true when the event belongs to the swipe and should not scroll anything.
    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.window === panel, event.hasPreciseScrollingDeltas else { return false }
        let phase: SwipeTracker.Phase = switch event.phase {
        case .began: .began
        case .changed: .changed
        case .ended, .cancelled: .ended
        default: .other
        }
        if phase == .began { swipeStart = NSEvent.mouseLocation }
        let start = swipeStart ?? NSEvent.mouseLocation
        let onNotch = collapsedRect.contains(start)
        if !model.isExpanded {
            guard onNotch else { return false }
            if phase == .began { hoverWork?.cancel(); hoverWork = nil }  // don't pop open mid-swipe
        }
        // With natural scrolling the deltas follow the fingers; otherwise they're reversed.
        let natural = event.isDirectionInvertedFromDevice
        let direction = swipe.feed(fingerDX: natural ? event.scrollingDeltaX : -event.scrollingDeltaX,
                                   fingerDY: natural ? event.scrollingDeltaY : -event.scrollingDeltaY,
                                   phase: phase, momentum: event.momentumPhase != [])
        switch direction {
        case .left?, .right?:
            if onNotch, services.media.nowPlaying != nil {
                direction == .left ? services.media.next() : services.media.previous()
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            } else if model.isExpanded {
                model.turnPage(forward: direction == .left)
            }
        case .up?:
            if model.isExpanded, headerBand.contains(start) { collapse() }
        case .down?:
            if !model.isExpanded { expand(tab: nil) }
        case nil:
            break
        }
        return swipe.owns || (!model.isExpanded && onNotch)
    }

    /// The open tray's top strip, beside and under the hardware notch, where nothing scrolls.
    private var headerBand: CGRect {
        let tray = model.geometry.screenRect(forShapeSize: NotchViewModel.expandedSize)
        let height = max(model.geometry.notchRect.height, 30) + 14
        return CGRect(x: tray.minX, y: tray.maxY - height, width: tray.width, height: height + 8)
    }

    /// Returns true when the key was handled and should not reach the focused view.
    private func handleKey(code: UInt16, characters: String?, flags: NSEvent.ModifierFlags) -> Bool {
        guard model.isExpanded else { return false }
        if code == 53 {
            collapse()
            return true
        }
        if flags.intersection(.deviceIndependentFlagsMask) == .command, characters == "," {
            model.openSettings()
            return true
        }
        let editingText = panel.firstResponder is NSText
        // ← and →: arrow keys carry the function and keypad flags, so those don't count as modifiers.
        // In a text field (the Menu Bar search) they stay with the field, which uses them.
        if !editingText, code == 123 || code == 124,
           flags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad]).isEmpty {
            model.turnPage(forward: code == 124)
            return true
        }
        if !editingText, flags.intersection(.deviceIndependentFlagsMask).isEmpty,
           let digit = characters.flatMap(Int.init), let tab = NotchTab(rawValue: digit) {
            model.select(tab)
            return true
        }
        return false
    }

    // MARK: Transitions

    func expand(tab: NotchTab?) {
        hoverWork?.cancel()
        hoverWork = nil
        panel.ignoresMouseEvents = false
        withAnimation(.notchSpring) {
            if let tab { model.select(tab, animated: false) }
            model.isHovering = false
            model.isExpanded = true
        }
        // Mouse-moved events stop reaching the global monitor while the cursor is over our own
        // panel, so poll the pointer while open to catch exits reliably.
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover(at: NSEvent.mouseLocation) }
        }
    }

    /// The app that was in front when the shortcut opened the tray; it gets focus back.
    private var appBeforeKeyboardOpen: NSRunningApplication?

    /// The global shortcut: opens on the Menu Bar tab with search focused, or closes. NotchHub
    /// has to become the active app for the typing to reach the tray rather than that app.
    func toggleFromKeyboard() {
        if model.isExpanded { return collapse() }
        appBeforeKeyboardOpen = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        expand(tab: .menuBar)
        model.openedByKeyboard = true
        panel.makeKeyAndOrderFront(nil)
    }

    var screenFrame: CGRect { screen.frame }

    func collapse() {
        guard model.isExpanded else { return }
        if model.openedByKeyboard, NSApp.isActive, let previous = appBeforeKeyboardOpen,
           previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate()
        }
        appBeforeKeyboardOpen = nil
        model.openedByKeyboard = false
        pollTimer?.invalidate()
        pollTimer = nil
        withAnimation(.notchSpring) { model.isExpanded = false }
        if panel.isKeyWindow { panel.resignKey() }
        panel.ignoresMouseEvents = !collapsedRect.contains(NSEvent.mouseLocation)
    }
}
