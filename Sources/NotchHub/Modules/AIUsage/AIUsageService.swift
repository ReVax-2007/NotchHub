import Foundation
import Observation

@MainActor @Observable
final class AIUsageService {
    private(set) var usages: [ProviderUsage]
    private(set) var isRefreshing = false
    private(set) var lastRefresh: Date?

    private let providers: [any UsageProvider]
    @ObservationIgnored private var timer: Timer?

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
        guard !isRefreshing else { return }
        isRefreshing = true
        let providers = providers
        Task {
            let now = Date()
            let results = await withTaskGroup(of: (Int, ProviderUsage).self) { group in
                for (i, p) in providers.enumerated() {
                    group.addTask { (i, await p.fetch(now: now)) }
                }
                var out: [(Int, ProviderUsage)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }.map(\.1)
            }
            usages = results
            lastRefresh = now
            isRefreshing = false
        }
    }

    /// Providers worth surfacing beside the collapsed notch: an agent is working, or a limit is close.
    var attentionItems: [ProviderUsage] {
        usages.filter { $0.state == .ok && ($0.isActive || $0.peakFraction >= 0.8) }
    }
}
