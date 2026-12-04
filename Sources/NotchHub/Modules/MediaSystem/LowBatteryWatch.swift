import Foundation

/// When a device counts as low, and when it counts as charged again.
enum LowBatteryRule {
    static let threshold = 15
    /// Above this the device has been charged, so the next drop warns again.
    static let rearm = 20

    /// Devices that have just dropped to the threshold and weren't warned about on this charge,
    /// with the updated set of names already warned about.
    static func check(_ devices: [DeviceBattery], warned: Set<String>) -> (newlyLow: [DeviceBattery], warned: Set<String>) {
        var warned = warned
        for device in devices where device.percent > rearm { warned.remove(device.name) }
        let low = devices.filter { $0.percent <= threshold && !warned.contains($0.name) }
        warned.formUnion(low.map(\.name))
        return (low.sorted { $0.percent < $1.percent }, warned)
    }
}

/// Reads connected devices' charge every 15 minutes, whether or not the tray is open, and shows
/// a device that has run low in the closed notch for a few seconds, once per charge.
@MainActor @Observable
final class LowBatteryWatch {
    /// The device being shown in the notch right now.
    private(set) var showing: DeviceBattery?

    static let interval: TimeInterval = 15 * 60
    static let showFor: Duration = .seconds(6)

    @ObservationIgnored private var warned: Set<String> = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        // First read a minute after launch, out of the way of the launch work.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            self?.read()
        }
    }

    private func read() {
        Task { receive(await DeviceBatteries.read()) }
    }

    func receive(_ devices: [DeviceBattery]) {
        let result = LowBatteryRule.check(devices, warned: warned)
        warned = result.warned
        guard let lowest = result.newlyLow.first else { return }
        showing = lowest
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.showFor)
            guard !Task.isCancelled else { return }
            self?.showing = nil
        }
    }
}
