import SwiftUI

struct SystemCard: View {
    @Environment(SystemMonitor.self) private var system

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 9) {
                SectionLabel(text: "System")
                metric("CPU", value: "\(Int(system.cpu * 100))%", fraction: system.cpu)
                metric("Memory", value: ByteFormat.memory(system.memoryUsed),
                       fraction: Double(system.memoryUsed) / Double(max(system.memoryTotal, 1)))
                HStack(spacing: 8) {
                    Label(ByteFormat.rate(system.download), systemImage: "arrow.down")
                    Label(ByteFormat.rate(system.upload), systemImage: "arrow.up")
                }
                .labelStyle(TightLabel())
                .font(.system(size: 10)).monospacedDigit().foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                ForEach(system.devices.prefix(2)) { device in
                    HStack(spacing: 5) {
                        Image(systemName: device.symbol).frame(width: 14)
                        Text(device.name).lineLimit(1).truncationMode(.tail).foregroundStyle(.white.opacity(0.6))
                        Spacer(minLength: 2)
                        Text("\(device.percent)%").monospacedDigit()
                            .foregroundStyle(device.percent <= 20 ? UsageLevel.critical.color : .white.opacity(0.85))
                    }
                    .font(.system(size: 10))
                    .help(device.name)
                }
                Spacer(minLength: 0)
                if let battery = system.battery { batteryView(battery) }
            }
        }
        .onAppear { system.start() }
        .onDisappear { system.stop() }
    }

    private func metric(_ name: String, value: String, fraction: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(value).monospacedDigit().foregroundStyle(.white.opacity(0.9))
            }
            .font(.system(size: 10.5))
            MeterBar(fraction: fraction)
        }
    }

    private func batteryView(_ b: BatteryStatus) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: b.isCharging ? "battery.100percent.bolt" : b.percent > 50 ? "battery.75percent" : b.percent > 20 ? "battery.25percent" : "battery.0percent")
                    .foregroundStyle(b.percent <= 20 && !b.isOnAC ? UsageLevel.critical.color : .white.opacity(0.8))
                Text("\(b.percent)%").monospacedDigit().foregroundStyle(.white)
                if let w = b.watts, abs(w) >= 0.1 { Text(String(format: "%.1f W", abs(w))).monospacedDigit().foregroundStyle(.white.opacity(0.55)) }
            }
            .font(.system(size: 11, weight: .medium))
            Text(batteryDetail(b)).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func batteryDetail(_ b: BatteryStatus) -> String {
        guard let m = b.minutesRemaining else { return b.isOnAC ? (b.isCharging ? "Charging" : "On power adapter") : "Estimating…" }
        let time = "\(m / 60)h \(String(format: "%02d", m % 60))m"
        return b.isCharging ? "\(time) to full" : "\(time) left"
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) { configuration.icon.font(.system(size: 8, weight: .bold)); configuration.title }
    }
}
