import Foundation

/// A connected Bluetooth device's charge: AirPods, headphones, a Magic Mouse or Keyboard.
struct DeviceBattery: Equatable, Identifiable {
    var name: String
    var percent: Int
    var kind: String
    var id: String { name }

    var symbol: String {
        switch kind.lowercased() {
        case let k where k.contains("trackpad"): "rectangle.and.hand.point.up.left"
        case let k where k.contains("mouse"): "computermouse"
        case let k where k.contains("keyboard"): "keyboard"
        case let k where k.contains("headphone") || k.contains("headset") || k.contains("airpods"): "headphones"
        case let k where k.contains("speaker"): "hifispeaker"
        case let k where k.contains("controller") || k.contains("gamepad"): "gamecontroller"
        default: "dot.radiowaves.left.and.right"
        }
    }
}

enum DeviceBatteries {
    /// `system_profiler SPBluetoothDataType -json`: connected devices with a battery key.
    /// Earbuds report left and right; the lower one counts. The case is left out.
    static func parse(bluetooth json: Data) -> [DeviceBattery] {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return controllers.flatMap { ($0["device_connected"] as? [[String: [String: Any]]]) ?? [] }
            .flatMap { $0 }
            .compactMap { name, info in
                let levels = ["device_batteryLevelMain", "device_batteryLevel", "device_batteryLevelLeft", "device_batteryLevelRight"]
                    .compactMap { (info[$0] as? String).flatMap(percent) }
                guard let level = levels.min() else { return nil }
                return DeviceBattery(name: name, percent: level, kind: info["device_minorType"] as? String ?? name)
            }
    }

    /// `ioreg -r -k BatteryPercent -a`: Apple's mice, keyboards and trackpads, which
    /// system_profiler sometimes lists without a level.
    static func parse(ioreg plist: Data) -> [DeviceBattery] {
        guard let entries = (try? PropertyListSerialization.propertyList(from: plist, format: nil)) as? [[String: Any]] else { return [] }
        return entries.compactMap { entry in
            guard let name = entry["Product"] as? String, let level = entry["BatteryPercent"] as? Int else { return nil }
            return DeviceBattery(name: name, percent: level, kind: name)
        }
    }

    /// Both sources, one entry per device name, lowest charge first.
    static func merge(_ bluetooth: [DeviceBattery], _ ioreg: [DeviceBattery]) -> [DeviceBattery] {
        let extra = ioreg.filter { device in !bluetooth.contains { $0.name == device.name } }
        return (bluetooth + extra).sorted { ($0.percent, $0.name) < ($1.percent, $1.name) }
    }

    static func read() async -> [DeviceBattery] {
        async let profile = Shell.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"])
        async let registry = Shell.run("/usr/sbin/ioreg", ["-r", "-k", "BatteryPercent", "-a"])
        return merge(parse(bluetooth: Data((await profile ?? "").utf8)), parse(ioreg: Data((await registry ?? "").utf8)))
    }

    private static func percent(_ text: String) -> Int? {
        Int(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "%", with: ""))
    }
}
