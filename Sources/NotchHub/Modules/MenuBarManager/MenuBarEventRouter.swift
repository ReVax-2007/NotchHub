import CoreGraphics
import Foundation

/// Moves a menu bar item with mouse events addressed to its window instead of the screen, the
/// way Ice does: the cursor never moves and the item doesn't have to be drawn.
///
/// A ⌘ mouse-down picks the item up (its window ID in the event, the location off-screen), and a
/// mouse-up carrying the target's window ID drops it beside the target. Each event is posted to
/// the session event tap and, once seen there, to the owning process; a marker event posted to
/// that process first gates the run so the two arrive in order.
@MainActor
enum MenuBarEventRouter {
    private static let windowIDField = CGEventField(rawValue: 0x33)!

    enum Side { case left, right }

    /// Drops `item` on the `side` of `target`. Returns once both events were delivered; the
    /// caller checks the resulting frames.
    static func move(item: CGWindowID, of pid: pid_t, beside target: StatusWindow, side: Side) async -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        permitSyntheticEvents()
        let end = CGPoint(x: side == .left ? target.frame.minX : target.frame.maxX, y: target.frame.midY)
        guard let down = event(.leftMouseDown, at: CGPoint(x: 20_000, y: 20_000), window: item, pid: pid,
                               command: true, source: source),
              let up = event(.leftMouseUp, at: end, window: target.id, pid: pid, command: false, source: source)
        else { return false }
        guard await deliver(down, to: pid) else { return false }
        try? await Task.sleep(for: .milliseconds(60))
        guard await deliver(up, to: pid) else { return false }
        try? await Task.sleep(for: .milliseconds(120))
        return true
    }

    /// Clicks an item through its window, as Ice does: no cursor movement, no hit-testing of a
    /// screen position. `pid` must be the window's host (Control Center on macOS 26); addressed
    /// to the item's own app, or relayed through a process, the click is ignored. Returns once
    /// both events passed the session tap.
    static func click(window: StatusWindow, pid: pid_t) async -> Bool {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return false }
        permitSyntheticEvents()
        let point = CGPoint(x: window.frame.midX, y: window.frame.midY)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            guard let event = event(type, at: point, window: window.id, pid: pid, command: false, click: true, source: source),
                  await postToSession(event) else { return false }
        }
        return true
    }

    private static func event(_ type: CGEventType, at point: CGPoint, window: CGWindowID, pid: pid_t,
                               command: Bool, click: Bool = false, source: CGEventSource) -> CGEvent? {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point,
                                  mouseButton: .left) else { return nil }
        event.flags = command ? .maskCommand : []
        event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        event.setIntegerValueField(.eventSourceUserData, value: Int64.random(in: 1...Int64.max))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window))
        event.setIntegerValueField(windowIDField, value: Int64(window))
        if click { event.setIntegerValueField(.mouseEventClickState, value: 1) }
        return event
    }

    /// Synthetic events put the session into a suppression state that would drop them.
    private static func permitSyntheticEvents() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let all: CGEventFilterMask = [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents]
        source.setLocalEventsFilterDuringSuppressionState(all, state: .eventSuppressionStateRemoteMouseDrag)
        source.setLocalEventsFilterDuringSuppressionState(all, state: .eventSuppressionStateSuppressionInterval)
        source.localEventsSuppressionInterval = 0
    }

    // MARK: Delivery

    /// Holds a tap's handler for the C callback.
    private final class Tap {
        var port: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        let handle: (Tap, CGEventType, CGEvent) -> Unmanaged<CGEvent>?

        init(handle: @escaping (Tap, CGEventType, CGEvent) -> Unmanaged<CGEvent>?) { self.handle = handle }

        func install(pid: pid_t?, mask: CGEventMask, listenOnly: Bool) -> Bool {
            let callback: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<Tap>.fromOpaque(refcon).takeUnretainedValue()
                return tap.handle(tap, type, event)
            }
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            let options: CGEventTapOptions = listenOnly ? .listenOnly : .defaultTap
            port = if let pid {
                CGEvent.tapCreateForPid(pid: pid, place: .tailAppendEventTap, options: options,
                                        eventsOfInterest: mask, callback: callback, userInfo: refcon)
            } else {
                CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: options,
                                  eventsOfInterest: mask, callback: callback, userInfo: refcon)
            }
            guard let port else { return false }
            runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            return true
        }

        func remove() {
            if let port { CGEvent.tapEnable(tap: port, enable: false); CFMachPortInvalidate(port) }
            if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
            port = nil
            runLoopSource = nil
        }
    }

    /// Posts to the session tap and waits until the event has passed through it.
    private static func postToSession(_ event: CGEvent) async -> Bool {
        let eventID = event.getIntegerValueField(.eventSourceUserData)
        return await withCheckedContinuation { continuation in
            var finished = false
            var tap: Tap?
            func finish(_ ok: Bool) {
                guard !finished else { return }
                finished = true
                tap?.remove()
                continuation.resume(returning: ok)
            }
            let listener = Tap { _, _, received in
                if received.getIntegerValueField(.eventSourceUserData) == eventID {
                    DispatchQueue.main.async { finish(true) }
                }
                return Unmanaged.passUnretained(received)
            }
            tap = listener
            guard listener.install(pid: nil, mask: 1 << event.type.rawValue, listenOnly: true) else {
                finish(false)
                return
            }
            event.post(tap: .cgSessionEventTap)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { finish(false) }
        }
    }

    private static func deliver(_ event: CGEvent, to pid: pid_t) async -> Bool {
        guard let marker = CGEvent(source: nil) else { return false }
        let markerID = Int64.random(in: 1...Int64.max)
        marker.setIntegerValueField(.eventSourceUserData, value: markerID)
        let eventID = event.getIntegerValueField(.eventSourceUserData)

        return await withCheckedContinuation { continuation in
            var finished = false
            var taps: [Tap] = []
            func finish(_ ok: Bool) {
                guard !finished else { return }
                finished = true
                taps.forEach { $0.remove() }
                continuation.resume(returning: ok)
            }
            // At the process: swallow the marker and release the real event into the session tap.
            let gate = Tap { _, _, received in
                guard received.getIntegerValueField(.eventSourceUserData) == markerID else {
                    return Unmanaged.passUnretained(received)
                }
                event.post(tap: .cgSessionEventTap)
                return nil
            }
            // At the session tap: once the event passes, hand it to the process.
            let relay = Tap { _, _, received in
                if received.getIntegerValueField(.eventSourceUserData) == eventID {
                    event.postToPid(pid)
                    DispatchQueue.main.async { finish(true) }
                }
                return Unmanaged.passUnretained(received)
            }
            taps = [gate, relay]
            guard gate.install(pid: pid, mask: 1 << CGEventType.null.rawValue, listenOnly: false),
                  relay.install(pid: nil, mask: 1 << event.type.rawValue, listenOnly: true) else {
                finish(false)
                return
            }
            marker.postToPid(pid)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { finish(false) }
        }
    }
}
