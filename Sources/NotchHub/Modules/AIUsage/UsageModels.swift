import Foundation

/// One rate-limit window of one provider (a 5-hour session, a week, one model's quota).
struct UsageWindow: Equatable, Identifiable {
    var id: String { label }
    let label: String
    /// 0...1, or nil when the limit is unknown (e.g. no Claude budget configured).
    let usedFraction: Double?
    let resetsAt: Date?
    var detail: String = ""

    /// How the window reads at `now`: once its reset time has passed, its usage is back to zero
    /// even before the next refresh brings new numbers.
    func displayed(at now: Date) -> UsageWindow {
        guard let resetsAt, resetsAt <= now else { return self }
        return UsageWindow(label: label, usedFraction: usedFraction == nil ? nil : 0, resetsAt: nil, detail: "Reset")
    }
}

enum ProviderState: Equatable {
    case ok
    case unavailable(String)
}

struct ProviderUsage: Equatable, Identifiable {
    let id: String
    let name: String
    var windows: [UsageWindow] = []
    /// An agent wrote to its log in the last couple of minutes.
    var isActive = false
    var state: ProviderState = .ok
    var subtitle = ""
    /// The numbers are NotchHub's guess (Claude without server limits), not the provider's own
    /// limits: no notifications or history for these.
    var isEstimate = false

    var peakFraction: Double { windows.compactMap(\.usedFraction).max() ?? 0 }
}

/// A source of usage data: files on disk, the provider's own process on 127.0.0.1, or (Claude,
/// when allowed in Settings) the provider's own API with the CLI's existing sign-in.
protocol UsageProvider: Sendable {
    func fetch(now: Date) async -> ProviderUsage
}

enum UsageLevel {
    case calm, warning, critical

    init(_ fraction: Double) {
        switch fraction {
        case ..<0.6: self = .calm
        case ..<0.85: self = .warning
        default: self = .critical
        }
    }
}
