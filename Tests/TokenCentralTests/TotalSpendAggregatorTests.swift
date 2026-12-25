import XCTest
@testable import TokenCentral

/// Covers the Total Spend card's aggregation and metric projection: which providers contribute,
/// how slices rank per metric, Cost/MTok math, and per-kind summing across accounts.
final class TotalSpendAggregatorTests: XCTestCase {
    private static let dayStart = Calendar.utc.startOfDay(for: Date(timeIntervalSince1970: 1_793_000_000))

    private func account(_ kind: ProviderKind, _ id: String) -> Provider {
        Provider(id: id, kind: kind)
    }

    private func snapshot(_ provider: Provider, spend: Double? = nil, tokens: Double? = nil, on dayOffset: Int = 0) -> ProviderSnapshot {
        var values: [UsageMeasure: Double] = [:]
        if let spend { values[.spend] = spend }
        if let tokens { values[.tokens] = tokens }
        let day = Calendar.utc.date(byAdding: .day, value: -dayOffset, to: Self.dayStart)!
        var snapshot = ProviderSnapshot(providerID: provider.id, displayName: provider.displayName, lines: [])
        snapshot.usageHistory = UsageHistory(
            calendar: .utc, asOf: Self.dayStart.addingTimeInterval(3600),
            days: [day: UsageDay(totals: UsageTotals(values: values))]
        )
        return snapshot
    }

    func testSumsDollarsAndTokensAcrossProviders() {
        let claude = account(.claude, "claude@1")
        let capy = account(.capy, "capy@1")
        let snapshots = [
            claude.id: snapshot(claude, spend: 2.50, tokens: 100_000),
            capy.id: snapshot(capy, spend: 7.25, tokens: 500_000)
        ]

        let total = TotalSpendAggregator.total(for: .today, accounts: [claude, capy], snapshots: snapshots)

        XCTAssertEqual(Set(total.slices.map(\.kind)), Set([.claude, .capy]))
        XCTAssertEqual(total.totalUSD, 9.75, accuracy: 0.0001)
        XCTAssertEqual(total.totalTokens, 600_000, accuracy: 0.0001)

        let spend = total.projection(for: .cost)
        XCTAssertEqual(spend.slices.map(\.kind), [.capy, .claude], "the larger spender ranks first")
        XCTAssertEqual(spend.centerValue, 9.75, accuracy: 0.0001)
    }

    func testProviderWithoutThePeriodIsExcludedNotZero() {
        let claude = account(.claude, "claude@1")
        let capy = account(.capy, "capy@1")
        let snapshots = [
            claude.id: snapshot(claude, spend: 1.00, on: 0),
            // Capy has spend for yesterday only — it must not appear in today's slices.
            capy.id: snapshot(capy, spend: 3.00, on: 1)
        ]

        let total = TotalSpendAggregator.total(for: .today, accounts: [claude, capy], snapshots: snapshots)
        XCTAssertEqual(total.slices.map(\.kind), [.claude])

        let yesterday = TotalSpendAggregator.total(for: .yesterday, accounts: [claude, capy], snapshots: snapshots)
        XCTAssertEqual(yesterday.slices.map(\.kind), [.capy])
    }

    func testAccountsOfOneKindSumIntoASingleSlice() {
        let first = account(.capy, "capy@1")
        let second = account(.capy, "capy@2")
        let snapshots = [
            first.id: snapshot(first, spend: 2.00, tokens: 100_000),
            second.id: snapshot(second, spend: 3.00, tokens: 300_000)
        ]

        let total = TotalSpendAggregator.total(for: .today, accounts: [first, second], snapshots: snapshots)

        XCTAssertEqual(total.slices.count, 1)
        XCTAssertEqual(total.slices[0].amountUSD, 5.00, accuracy: 0.0001)
        XCTAssertEqual(total.slices[0].tokenCount, 400_000, accuracy: 0.0001)
    }

    func testCostPerMtokProjectionRanksByRateAndBlendsTheCenter() {
        let claude = account(.claude, "claude@1")
        let capy = account(.capy, "capy@1")
        let snapshots = [
            claude.id: snapshot(claude, spend: 1.00, tokens: 1_000_000),   // $1/MTok
            capy.id: snapshot(capy, spend: 9.00, tokens: 1_000_000)        // $9/MTok
        ]

        let total = TotalSpendAggregator.total(for: .today, accounts: [claude, capy], snapshots: snapshots)
        let projection = total.projection(for: .costPerMtok)

        XCTAssertEqual(projection.slices.map(\.kind), [.capy, .claude])
        XCTAssertEqual(projection.centerValue, 5.0, accuracy: 0.0001, "$10 across 2M tokens blends to $5/MTok")
    }

    func testCostOnlyAndTokenOnlySlicesSplitAcrossMetrics() {
        let claude = account(.claude, "claude@1")
        let capy = account(.capy, "capy@1")
        let snapshots = [
            claude.id: snapshot(claude, spend: 2.00),
            capy.id: snapshot(capy, tokens: 400_000)
        ]

        let total = TotalSpendAggregator.total(for: .today, accounts: [claude, capy], snapshots: snapshots)

        XCTAssertEqual(total.projection(for: .cost).slices.map(\.kind), [.claude])
        XCTAssertEqual(total.projection(for: .tokens).slices.map(\.kind), [.capy])
        XCTAssertTrue(total.projection(for: .costPerMtok).isEmpty, "neither slice has both sides of the rate")
    }

    func testEmptyWhenNothingWasReported() {
        let claude = account(.claude, "claude@1")
        let total = TotalSpendAggregator.total(for: .today, accounts: [claude], snapshots: [:])
        XCTAssertTrue(total.isEmpty)
        XCTAssertTrue(total.projection(for: .cost).isEmpty)
    }

    func testLast30DaysSumsAcrossTheWindow() {
        let capy = account(.capy, "capy@1")
        var snapshot = ProviderSnapshot(providerID: capy.id, displayName: capy.displayName, lines: [])
        var days: [Date: UsageDay] = [:]
        for offset in 0..<30 {
            let day = Calendar.utc.date(byAdding: .day, value: -offset, to: Self.dayStart)!
            days[day] = UsageDay(totals: UsageTotals(values: [.spend: 1.0, .tokens: 10_000]))
        }
        snapshot.usageHistory = UsageHistory(calendar: .utc, asOf: Self.dayStart.addingTimeInterval(3600), days: days)

        let total = TotalSpendAggregator.total(for: .last30, accounts: [capy], snapshots: [capy.id: snapshot])

        XCTAssertEqual(total.totalUSD, 30.0, accuracy: 0.0001)
        XCTAssertEqual(total.totalTokens, 300_000, accuracy: 0.0001)
    }

    func testTokenOnlyProviderIsCostedFromPublicPricesAndMarkedEstimated() {
        let codex = account(.codex, "codex@1")
        var snapshot = ProviderSnapshot(providerID: codex.id, displayName: codex.displayName, lines: [])
        let day = UsageDay(
            totals: UsageTotals(values: [.tokens: 1_000_000, .inputTokens: 750_000, .outputTokens: 250_000]),
            byModel: ["gpt-5": UsageTotals(values: [.tokens: 1_000_000])]
        )
        snapshot.usageHistory = UsageHistory(
            calendar: .utc, asOf: Self.dayStart.addingTimeInterval(3600),
            days: [Self.dayStart: day]
        )

        let total = TotalSpendAggregator.total(
            for: .today, accounts: [codex], snapshots: [codex.id: snapshot], pricing: .bundled
        )
        let slice = total.slices[0]

        XCTAssertEqual(slice.amountUSD, 3.4375, accuracy: 0.0001, "75% at $1.25/M input and 25% at $10/M output")
        XCTAssertTrue(slice.estimated)
        let cost = total.projection(for: .cost)
        XCTAssertEqual(cost.slices.first?.estimated, true)
        XCTAssertEqual(cost.centerValue, 3.4375, accuracy: 0.0001)
    }

    func testReportedDollarsArePreferredOverAnEstimate() {
        let cursor = account(.cursor, "cursor@1")
        var snapshot = ProviderSnapshot(providerID: cursor.id, displayName: cursor.displayName, lines: [])
        snapshot.usageHistory = UsageHistory(
            calendar: .utc, asOf: Self.dayStart.addingTimeInterval(3600),
            days: [Self.dayStart: UsageDay(
                totals: UsageTotals(values: [.spend: 2.0, .tokens: 1_000_000]),
                byModel: ["gpt-5": UsageTotals(values: [.tokens: 1_000_000])]
            )]
        )

        let total = TotalSpendAggregator.total(
            for: .today, accounts: [cursor], snapshots: [cursor.id: snapshot], pricing: .bundled
        )
        XCTAssertEqual(total.slices[0].amountUSD, 2.0, accuracy: 0.0001)
        XCTAssertFalse(total.slices[0].estimated)
    }

    func testADollarFreeProviderWithUnknownModelsAddsTokensButNoCost() {
        let cursor = account(.cursor, "cursor@1")
        var snapshot = ProviderSnapshot(providerID: cursor.id, displayName: cursor.displayName, lines: [])
        snapshot.usageHistory = UsageHistory(
            calendar: .utc, asOf: Self.dayStart.addingTimeInterval(3600),
            days: [Self.dayStart: UsageDay(
                totals: UsageTotals(values: [.spend: 0, .tokens: 1_000]),
                byModel: ["composer-2": UsageTotals(values: [.tokens: 1_000])]
            )]
        )

        let total = TotalSpendAggregator.total(
            for: .today, accounts: [cursor], snapshots: [cursor.id: snapshot], pricing: .bundled
        )
        XCTAssertTrue(total.projection(for: .cost).isEmpty)
        XCTAssertEqual(total.projection(for: .tokens).centerValue, 1_000, accuracy: 0.0001)
    }
}
