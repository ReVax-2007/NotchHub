import Foundation
import Observation

@MainActor @Observable
final class AIUsageService {
    private(set) var usages: [ProviderUsage]
    private(set) var lastRefresh: Date?
    /// Providers whose fetch hasn't returned. Each provider refreshes on its own, so one stuck
    /// provider (a keychain prompt, a slow server) never holds up the others.
    private var inFlight: Set<Int> = []
    var isRefreshing: Bool { !inFlight.isEmpty }

    let history = UsageHistory()
    @ObservationIgnored private let notifier = LimitNotifier()

    private let providers: [any UsageProvider]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var resetRefresh: Timer?

    init(providers: [any UsageProvider] = [ClaudeUsageProvider(), CodexUsageProvider(), AntigravityUsageProvider()]) {
        self.providers = providers
        usages = [
            ProviderUsage(id: "claude", name: "Claude Code", state: .unavailable("Loading…")),
            ProviderUsage(id: "codex", name: "Codex CLI", state: .unavailable("Loading…")),
            ProviderUsage(id: "antigravity", name: "Antigravity", state: .unavailable("Loading…")),
        ]
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let now = Date()
        for (index, provider) in providers.enumerated() where inFlight.insert(index).inserted {
            Task {
                let result = await provider.fetch(now: now)
                if usages.indices.contains(index) { usages[index] = result }
                history.record(result, at: now)
                notifier.check(usages)
                inFlight.remove(index)
                lastRefresh = now
                scheduleResetRefresh()
            }
        }
    }

    /// Refreshes again just after the next window resets, rather than up to a minute later.
    private func scheduleResetRefresh() {
        let now = Date()
        guard let next = usages.flatMap(\.windows).compactMap(\.resetsAt).filter({ $0 > now }).min(),
              next.timeIntervalSince(now) < 60 else { return }
        resetRefresh?.invalidate()
        resetRefresh = Timer.scheduledTimer(withTimeInterval: next.timeIntervalSince(now) + 2, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Providers worth surfacing beside the collapsed notch: an agent is working, or a limit is close.
    var attentionItems: [ProviderUsage] {
        usages.filter { $0.state == .ok && ($0.isActive || $0.peakFraction >= 0.8) }
    }
}
