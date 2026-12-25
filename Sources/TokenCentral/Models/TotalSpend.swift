import Foundation

/// The spend period the Total Spend card can show, matching the windows the history rows report.
enum TotalSpendPeriod: String, CaseIterable, Identifiable, Sendable {
    case today
    case yesterday
    case last30

    var id: String { rawValue }

    var window: UsageWindow {
        switch self {
        case .today: .today
        case .yesterday: .yesterday
        case .last30: .lastDays(30)
        }
    }

    /// Compact segment title for the period switcher — "Last 30 Days" doesn't fit three-across
    /// in the popover without shrinking every segment.
    var shortLabel: String {
        switch self {
        case .today: String(localized: "Today")
        case .yesterday: String(localized: "Yesterday")
        case .last30: String(localized: "30 Days")
        }
    }
}

/// Which quantity the Total Spend card's ring, center, and legend show. The title menu persists this
/// choice; the aggregator always collects both dollars and tokens so flipping modes doesn't re-scan.
enum TotalSpendMetric: String, CaseIterable, Identifiable, Sendable {
    /// Menu order is declaration order: Cost → Cost/MTok → Tokens. Cost is the default.
    case cost
    case costPerMtok
    case tokens

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cost: String(localized: "Cost")
        case .costPerMtok: String(localized: "Cost/MTok")
        case .tokens: String(localized: "Tokens")
        }
    }

    /// Empty-state copy when no provider qualifies for this metric in the selected period.
    var emptyMessage: String {
        switch self {
        case .cost: String(localized: "No cost data for this period")
        case .costPerMtok: String(localized: "No cost-per-token data for this period")
        case .tokens: String(localized: "No token data for this period")
        }
    }
}

/// One provider kind's contribution to a period's total: dollars and tokens summed across its accounts.
struct TotalSpendSlice: Identifiable, Equatable {
    let kind: ProviderKind
    /// What the provider reported, or an estimate from token counts when it reported no dollars.
    let amountUSD: Double
    let tokenCount: Double
    /// Whether `amountUSD` was estimated from token counts at public list prices instead of reported.
    var estimated: Bool = false

    var id: String { kind.rawValue }

    /// Dollars per million tokens for this provider alone. `nil` when either side is missing.
    var costPerMtok: Double? {
        guard amountUSD > 0, tokenCount > 0 else { return nil }
        return (amountUSD / tokenCount) * 1_000_000
    }
}

/// One provider's ready-to-draw contribution under a chosen metric: the amount that sizes the ring
/// and ranks the legend.
struct TotalSpendProjectedSlice: Identifiable, Equatable {
    let kind: ProviderKind
    let displayAmount: Double
    var estimated: Bool = false

    var id: String { kind.rawValue }
}

/// A period's cross-provider totals under one metric: ranked slices, center value, and estimate flag.
struct TotalSpendProjection: Equatable {
    let metric: TotalSpendMetric
    let slices: [TotalSpendProjectedSlice]
    let centerValue: Double

    var isEmpty: Bool { slices.isEmpty }
}

/// A period's cross-provider raw totals: every provider kind that contributed dollars and/or tokens.
/// Presentation (include / rank / center) is `projection(for:)`.
struct TotalSpend: Equatable {
    let period: TotalSpendPeriod
    let slices: [TotalSpendSlice]

    var totalUSD: Double { slices.reduce(0) { $0 + $1.amountUSD } }
    var totalTokens: Double { slices.reduce(0) { $0 + $1.tokenCount } }
    /// Raw storage empty — no provider had dollars or tokens for the period.
    var isEmpty: Bool { slices.isEmpty }

    /// Filters, ranks, and computes the center value for the title menu's selected metric.
    func projection(for metric: TotalSpendMetric) -> TotalSpendProjection {
        let included: [(slice: TotalSpendSlice, display: Double)] = slices.compactMap { slice in
            switch metric {
            case .cost:
                guard slice.amountUSD > 0 else { return nil }
                return (slice, slice.amountUSD)
            case .tokens:
                guard slice.tokenCount > 0 else { return nil }
                return (slice, slice.tokenCount)
            case .costPerMtok:
                guard let rate = slice.costPerMtok else { return nil }
                return (slice, rate)
            }
        }

        let ranked = included.sorted { lhs, rhs in
            if lhs.display != rhs.display { return lhs.display > rhs.display }
            return lhs.slice.kind.displayName.localizedStandardCompare(rhs.slice.kind.displayName) == .orderedAscending
        }

        let projected = ranked.map {
            TotalSpendProjectedSlice(
                kind: $0.slice.kind, displayAmount: $0.display, estimated: metric == .tokens ? false : $0.slice.estimated
            )
        }

        let center: Double
        switch metric {
        case .cost:
            center = ranked.reduce(0) { $0 + $1.slice.amountUSD }
        case .tokens:
            center = ranked.reduce(0) { $0 + $1.slice.tokenCount }
        case .costPerMtok:
            let usd = ranked.reduce(0) { $0 + $1.slice.amountUSD }
            let tokens = ranked.reduce(0) { $0 + $1.slice.tokenCount }
            center = tokens > 0 ? (usd / tokens) * 1_000_000 : 0
        }

        return TotalSpendProjection(metric: metric, slices: projected, centerValue: center)
    }
}

/// Sums per-account history into cross-provider totals — the data source for the dashboard's Total
/// Spend ring card. Pure and synchronous: it reads already-refreshed `ProviderSnapshot`s and never
/// fetches. Accounts aggregate per provider kind, so two Claude accounts read as one Claude slice;
/// hidden accounts leave every display, this one included. A period the account never reported is
/// excluded, never zero.
enum TotalSpendAggregator {
    /// The total for one period across `accounts`, summed per provider kind.
    static func total(
        for period: TotalSpendPeriod,
        accounts: [Provider],
        snapshots: [String: ProviderSnapshot],
        pricing: ModelPriceBook? = nil
    ) -> TotalSpend {
        var dollars: [ProviderKind: Double] = [:]
        var tokens: [ProviderKind: Double] = [:]
        var estimated: Set<ProviderKind> = []
        for account in accounts {
            guard let history = snapshots[account.id]?.usageHistory else { continue }
            let usage = history.summary(over: period.window).usage
            let totals = usage.totals
            if let spend = totals[.spend], spend > 0 {
                dollars[account.kind, default: 0] += spend
            } else if let pricing, let estimate = pricing.estimatedCost(of: usage) {
                dollars[account.kind, default: 0] += estimate
                estimated.insert(account.kind)
            }
            if let count = totals[.tokens], count > 0 {
                tokens[account.kind, default: 0] += count
            }
        }
        let kinds = Set(dollars.keys).union(tokens.keys)
        let slices = kinds.map { kind in
            TotalSpendSlice(
                kind: kind, amountUSD: dollars[kind] ?? 0, tokenCount: tokens[kind] ?? 0,
                estimated: estimated.contains(kind)
            )
        }
        return TotalSpend(period: period, slices: slices)
    }
}
