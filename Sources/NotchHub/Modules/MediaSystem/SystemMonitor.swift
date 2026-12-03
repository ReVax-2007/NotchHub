import Darwin
import Foundation
import IOKit
import IOKit.ps
import Observation

struct CPUTicks: Equatable {
    var user: UInt64, system: UInt64, idle: UInt64, nice: UInt64
}

enum SystemMath {
    static func cpuUsage(previous: CPUTicks, current: CPUTicks) -> Double {
        let busy = Double((current.user &- previous.user) + (current.system &- previous.system) + (current.nice &- previous.nice))
        let total = busy + Double(current.idle &- previous.idle)
        return total > 0 ? busy / total : 0
    }

    /// Bytes per second between two counter reads. Interface counters reset when a link goes
    /// down, so a decrease reads as zero rather than a huge wrapped value.
    static func rate(previous: UInt64, current: UInt64, interval: TimeInterval) -> Double {
        guard interval > 0, current >= previous else { return 0 }
        return Double(current - previous) / interval
    }
}

struct BatteryStatus: Equatable {
    var percent: Int
    var isCharging: Bool
    var isOnAC: Bool
    /// Minutes to empty (on battery) or to full (charging); nil while macOS is still estimating.
    var minutesRemaining: Int?
    /// Positive = drawing from the battery, negative = charging.
    var watts: Double?
}

@MainActor @Observable
final class SystemMonitor {
    private(set) var cpu: Double = 0
    private(set) var memoryUsed: UInt64 = 0
    let memoryTotal = ProcessInfo.processInfo.physicalMemory
    private(set) var download: Double = 0
    private(set) var upload: Double = 0
    private(set) var battery: BatteryStatus?
    /// Bluetooth devices' charge, read every five minutes while visible (system_profiler is slow).
    private(set) var devices: [DeviceBattery] = []

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTicks: CPUTicks?
    @ObservationIgnored private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    @ObservationIgnored private var subscribers = 0
    @ObservationIgnored private var devicesReadAt: Date?

    /// Reference-counted so every visible view can start/stop without stopping another.
    func start() {
        subscribers += 1
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        subscribers = max(subscribers - 1, 0)
        guard subscribers == 0 else { return }
        timer?.invalidate()
        timer = nil
        lastTicks = nil
        lastNet = nil
    }

    private func sample() {
        if let ticks = Self.readTicks() {
            if let lastTicks { cpu = SystemMath.cpuUsage(previous: lastTicks, current: ticks) }
            lastTicks = ticks
        }
        memoryUsed = Self.readMemoryUsed() ?? memoryUsed
        let net = Self.readNetworkBytes()
        let now = Date()
        if let lastNet {
            let dt = now.timeIntervalSince(lastNet.at)
            download = SystemMath.rate(previous: lastNet.rx, current: net.rx, interval: dt)
            upload = SystemMath.rate(previous: lastNet.tx, current: net.tx, interval: dt)
        }
        lastNet = (net.rx, net.tx, now)
        battery = Self.readBattery()
        if devicesReadAt.map({ now.timeIntervalSince($0) > 300 }) ?? true {
            devicesReadAt = now
            Task { devices = await DeviceBatteries.read() }
        }
    }

    private static func readTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CPUTicks(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1),
                        idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    private static func readMemoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(sysconf(_SC_PAGESIZE))  // same as vm_kernel_page_size, which Swift 6 rejects as a global var
        // Matches Activity Monitor's "Memory Used": app (active) + wired + compressed.
        return (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    private static func readNetworkBytes() -> (rx: UInt64, tx: UInt64) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
        defer { freeifaddrs(head) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = ptr.pointee
            guard ifa.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  ifa.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let raw = ifa.ifa_data else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(data.ifi_ibytes)
            tx += UInt64(data.ifi_obytes)
        }
        return (rx, tx)
    }

    private static func readBattery() -> BatteryStatus? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let current = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = d[kIOPSMaxCapacityKey] as? Int ?? 100
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = (charging ? d[kIOPSTimeToFullChargeKey] : d[kIOPSTimeToEmptyKey]) as? Int
            return BatteryStatus(percent: max > 0 ? current * 100 / max : current,
                                 isCharging: charging,
                                 isOnAC: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                                 minutesRemaining: (minutes ?? -1) > 0 ? minutes : nil,
                                 watts: readBatteryWatts())
        }
        return nil
    }

    /// Voltage (mV) × amperage (mA, negative while discharging) from the smart battery.
    private static func readBatteryWatts() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Int? {
            (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber)?.intValue
        }
        guard let mv = value("Voltage"), let ma = value("InstantAmperage") ?? value("Amperage") else { return nil }
        return -Double(mv) * Double(ma) / 1_000_000
    }
}
