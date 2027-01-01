import Foundation

/// Tracks pool quota for Antigravity via the official `agy usage --json` CLI command, plus local
/// token usage and estimated spend from Antigravity conversation databases.
@MainActor
final class AntigravityProvider: ProviderRuntime {
    let provider = Provider(id: "antigravity", displayName: "Antigravity", icon: .providerMark("antigravity"))

    let cli: AntigravityCLI
    let dbUsageScanner: AntigravityDbUsageScanner
    let now: @Sendable () -> Date
    let pricing: @Sendable () async -> ModelPricing

    private static let usageSourceNote = "From your Antigravity conversations (estimated)"

    init(
        cli: AntigravityCLI = AntigravityCLI(),
        dbUsageScanner: AntigravityDbUsageScanner = AntigravityDbUsageScanner(),
        now: @escaping @Sendable () -> Date = Date.init,
        pricing: @escaping @Sendable () async -> ModelPricing = { await ModelPricingStore.shared.current() }
    ) {
        self.cli = cli
        self.dbUsageScanner = dbUsageScanner
        self.now = now
        self.pricing = pricing
    }

    var widgetDescriptors: [WidgetDescriptor] {
        [
            .percent(id: AntigravityMetric.geminiID, provider: provider, title: AntigravityMetric.sessionLabel, sessionStartSignal: .zeroUsage)
                .exportingLimit("geminiSession", unit: "percent"),
            .percent(id: AntigravityMetric.geminiWeeklyID, provider: provider, title: AntigravityMetric.weeklyLabel)
                .exportingLimit("geminiWeekly", unit: "percent"),
            .percent(id: AntigravityMetric.claudeID, provider: provider, title: AntigravityMetric.claudeLabel, sessionStartSignal: .zeroUsage)
                .exportingLimit("nonGeminiSession", unit: "percent"),
            .percent(id: AntigravityMetric.claudeWeeklyID, provider: provider, title: AntigravityMetric.claudeWeeklyLabel)
                .exportingLimit("nonGeminiWeekly", unit: "percent"),
            .usageTrend(provider: provider)
                .exportingHistory(
                    scope: .machineLocal,
                    estimatedCost: true,
                    sourceNote: Self.usageSourceNote
                )
        ] + WidgetDescriptor.spendTiles(provider: provider)
    }

    func hasLocalCredentials() async -> Bool {
        await loadOffMainActor { [cli] in cli.isInstalled }
    }

    func refresh() async -> ProviderSnapshot {
        do {
            let data = try await loadOffMainActor { [cli] in
                try cli.usage()
            }
            var lines = try AntigravityUsageMapper.parseCLIUsage(data)
            let refreshedAt = now()
            var usageHistory: ProviderUsageHistory?

            if let scan = await dbUsageScanner.scan(daysBack: 30, now: refreshedAt, pricing: await pricing()) {
                usageHistory = ProviderUsageHistory(
                    series: scan.series,
                    modelUsage: scan.modelUsage,
                    unknownModelsByDay: scan.unknownModelsByDay
                )
                SpendTileMapper.appendTokenUsage(
                    scan.series,
                    to: &lines,
                    now: refreshedAt,
                    unknownModelsByDay: scan.unknownModelsByDay,
                    modelUsage: scan.modelUsage,
                    modelSourceNote: Self.usageSourceNote
                )
                SpendTileMapper.appendUsageTrend(
                    scan.series,
                    to: &lines,
                    now: refreshedAt,
                    note: Self.usageSourceNote
                )
            }

            return ProviderSnapshot.make(
                provider: provider,
                plan: nil,
                lines: lines,
                refreshedAt: refreshedAt,
                usageHistory: usageHistory
            )
        } catch {
            return ProviderSnapshot.error(provider: provider, error: error)
        }
    }
}
