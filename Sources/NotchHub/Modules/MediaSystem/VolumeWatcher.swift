import AudioToolbox
import CoreAudio
import Foundation

/// Shows volume and mute changes in the collapsed notch for a moment. Listens to the default
/// output device through CoreAudio; the system's own volume HUD is left alone. Brightness has
/// no public API, so it isn't shown.
@MainActor @Observable
final class VolumeWatcher {
    private(set) var level: Float = 0
    private(set) var muted = false
    /// True for a moment after a change.
    private(set) var isShowing = false

    @ObservationIgnored private var device = AudioObjectID(kAudioObjectUnknown)
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var listener: AudioObjectPropertyListenerBlock?
    @ObservationIgnored private var deviceListener: AudioObjectPropertyListenerBlock?

    static let showFor: Duration = .seconds(1.5)

    private static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    private static var muteAddress = address(kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
    private static var defaultDeviceAddress = address(kAudioHardwarePropertyDefaultOutputDevice)

    func start() {
        guard deviceListener == nil else { return }
        let onDevice: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bind() }
        }
        deviceListener = onDevice
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, .main, onDevice)
        bind()
    }

    /// Follows the default output: listens to the new device and reads its level without showing it.
    private func bind() {
        if let listener, device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &Self.volumeAddress, .main, listener)
            AudioObjectRemovePropertyListenerBlock(device, &Self.muteAddress, .main, listener)
        }
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &Self.defaultDeviceAddress, 0, nil, &size, &id) == noErr else { return }
        device = id
        (level, muted) = (read(Self.volumeAddress, as: Float32.self) ?? 0, (read(Self.muteAddress, as: UInt32.self) ?? 0) != 0)
        let onChange: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.changed() }
        }
        listener = onChange
        AudioObjectAddPropertyListenerBlock(device, &Self.volumeAddress, .main, onChange)
        AudioObjectAddPropertyListenerBlock(device, &Self.muteAddress, .main, onChange)
    }

    private func changed() {
        guard let volume = read(Self.volumeAddress, as: Float32.self) else { return }
        show(level: volume, muted: (read(Self.muteAddress, as: UInt32.self) ?? 0) != 0)
    }

    /// Shows a new level for a moment. Internal so the screenshot run can call it.
    func show(level volume: Float, muted mute: Bool) {
        guard volume != level || mute != muted else { return }
        (level, muted) = (volume, mute)
        guard UserDefaults.standard.object(forKey: SettingsKey.volumeInNotch) as? Bool ?? true else { return }
        isShowing = true
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.showFor)
            guard !Task.isCancelled else { return }
            self?.isShowing = false
        }
    }

    private func read<T>(_ address: AudioObjectPropertyAddress, as: T.Type) -> T? {
        var address = address
        guard AudioObjectHasProperty(device, &address) else { return nil }
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, value) == noErr ? value.pointee : nil
    }

    var symbol: String {
        muted || level == 0 ? "speaker.slash.fill" : level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }
}
