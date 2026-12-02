import Carbon.HIToolbox

/// A system-wide shortcut through Carbon's hot key API: it needs no Accessibility permission and
/// the keystroke never reaches the frontmost app.
@MainActor
final class GlobalHotKey {
    static let description = "⌃⌥Space"

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    /// ⌃⌥Space. Returns nil if the shortcut can't be registered.
    init?(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }
        guard InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec,
                                  Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x4E48_4B59), id: 1)  // "NHKY"
        guard RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), id,
                                  GetApplicationEventTarget(), 0, &hotKey) == noErr else {
            RemoveEventHandler(handler)
            return nil
        }
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}
