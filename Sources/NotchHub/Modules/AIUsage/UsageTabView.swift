import SwiftUI

struct UsageTabView: View {
    @Environment(AIUsageService.self) private var service
    @Environment(AgentAlerts.self) private var agents

    var body: some View {
        HStack(spacing: 10) {
            if !agents.alerts.isEmpty { AlertsCard() }
            ForEach(service.usages) { ProviderCard(usage: $0) }
        }
    }
}

/// Claude Code sessions waiting for you or finished; clicking one jumps back to its app.
private struct AlertsCard: View {
    @Environment(AgentAlerts.self) private var agents

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Sessions").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Button("Clear") { agents.dismissAll() }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(agents.alerts.prefix(3)) { alert in
                        Button { agents.open(alert) } label: { row(alert) }
                            .buttonStyle(PressScaleStyle())
                    }
                    if agents.alerts.count > 3 {
                        Text("+\(agents.alerts.count - 3) more").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(width: 230)
    }

    private func row(_ alert: AgentAlerts.Alert) -> some View {
        let needsInput = alert.kind == .needsInput
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: needsInput ? "bell.fill" : "checkmark.circle.fill")
                .font(.system(size: 11)).foregroundStyle(needsInput ? UsageLevel.warning.color : UsageLevel.calm.color)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.project).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(alert.message).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.6)).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .contentShape(Rectangle())
    }
}

/// One provider: up to two rings (session / weekly, or the two most-used models), then compact
/// bars for any further windows, each with a live countdown to its reset.
private struct ProviderCard: View {
    let usage: ProviderUsage

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(usage.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white)
                    if usage.isActive {
                        Text("Running")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(UsageLevel.calm.color.opacity(0.18)))
                            .foregroundStyle(UsageLevel.calm.color)
                    }
                    Spacer(minLength: 0)
                }
                switch usage.state {
                case .unavailable(let reason):
                    EmptyStateLabel(symbol: "tray", text: reason)
                case .ok:
                    content
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(usage.windows.prefix(2).map { $0.displayed(at: context.date) }) { window in
                        VStack(spacing: 4) {
                            UsageRing(fraction: window.usedFraction)
                            Text(window.label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                            Text(resetText(window, now: context.date))
                                .font(.system(size: 10, design: .rounded)).monospacedDigit()
                                .foregroundStyle(.white.opacity(0.5))
                        }
                        .frame(maxWidth: .infinity)
                        .help(window.detail)
                    }
                }
                ForEach(usage.windows.dropFirst(2).prefix(2).map { $0.displayed(at: context.date) }) { window in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(window.label).lineLimit(1)
                            Spacer()
                            Text(resetText(window, now: context.date)).monospacedDigit()
                        }
                        .font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.55))
                        MeterBar(fraction: window.usedFraction ?? 0)
                    }
                }
                Spacer(minLength: 0)
                if !usage.subtitle.isEmpty, usage.windows.count <= 2 {
                    Text(usage.subtitle).font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.35)).lineLimit(1)
                }
            }
        }
    }

    private func resetText(_ window: UsageWindow, now: Date) -> String {
        guard let reset = window.resetsAt else { return window.detail }
        return "resets in \(Countdown.format(from: now, to: reset))"
    }
}
