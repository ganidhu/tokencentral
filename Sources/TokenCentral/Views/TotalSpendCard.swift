import AppKit
import SwiftUI

/// The dashboard's cross-provider Total Spend section, restored from the pre-rebuild OpenUsage: a
/// period picker (Today / Yesterday / 30 Days) over a donut ring whose sectors are each provider's
/// share of the selected metric, with the total in the center and a ranked legend beside it. The
/// title is a pull-down menu for Cost / Cost/MTok / Tokens. Data comes from `TotalSpendAggregator`
/// over the same snapshots the provider cards render. Shown whenever any account reports history
/// and the Display setting is on; a period or metric with nothing to show uses a quiet empty state
/// instead of hiding the card.
struct TotalSpendCard: View {
    @Environment(LayoutStore.self) private var layout
    @Environment(WidgetDataStore.self) private var dataStore
    @Environment(\.colorScheme) private var colorScheme

    /// The selected period survives popover closes and relaunches, like the meter-style toggles.
    @AppStorage(TotalSpendSetting.periodKey) private var periodRawValue = TotalSpendPeriod.today.rawValue
    /// The selected metric (Cost / Cost/MTok / Tokens) survives the same way.
    @AppStorage(TotalSpendSetting.metricKey) private var metricRawValue = TotalSpendMetric.cost.rawValue
    /// Prices used to estimate providers that report tokens but no dollars.
    @State private var priceStore = ModelPriceStore.shared

    private var period: TotalSpendPeriod {
        TotalSpendPeriod(rawValue: periodRawValue) ?? .today
    }

    private var metric: TotalSpendMetric {
        TotalSpendMetric(rawValue: metricRawValue) ?? .cost
    }

    /// The accounts the card may aggregate. Hidden accounts leave every display, this one included.
    private var accounts: [Provider] {
        layout.registry.providers.filter { !$0.isHidden }
    }

    private var total: TotalSpend {
        TotalSpendAggregator.total(
            for: period, accounts: accounts, snapshots: dataStore.snapshots, pricing: priceStore.book
        )
    }

    private var projection: TotalSpendProjection {
        total.projection(for: metric)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardGrid.headerGap) {
            header
            card
        }
        .task { await priceStore.refreshIfNeeded() }
    }

    // MARK: - Header

    /// Section header matching the provider headers' scale: title menu leading.
    private var header: some View {
        HStack(spacing: 5) {
            metricMenu
            Image(systemName: "info.circle")
                .imageScale(.small)
                .foregroundStyle(.secondary)
                .hoverTooltip(infoTooltip)
            Spacer(minLength: 8)
        }
        .padding(.leading, 4)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
    }

    /// Title that is itself the metric switch — a plain pull-down with zero extra chrome.
    private var metricMenu: some View {
        Menu {
            ForEach(TotalSpendMetric.allCases) { option in
                Button {
                    metricRawValue = option.rawValue
                } label: {
                    if option == metric {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(metric.title)
                    .font(DashboardGrid.headerFont)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Total Spend Metric"))
        .accessibilityValue(metric.title)
    }

    /// Names the provider kinds actually feeding the ring, so the tooltip can't lie about what the
    /// total reflects.
    private var infoTooltip: String {
        let kinds = projection.slices.map(\.kind.displayName)
        let base = kinds.isEmpty
            ? String(localized: "Totals across every provider that reports usage history.")
            : String(localized: "Only includes \(kinds.formatted(.list(type: .and))).")
        let estimated = projection.slices.filter(\.estimated).map(\.kind.displayName)
        guard !estimated.isEmpty else { return base }
        return base + " " + String(localized: "Costs for \(estimated.formatted(.list(type: .and))) are estimated from public API prices.")
    }

    // MARK: - Card

    private var card: some View {
        VStack(spacing: 12) {
            GliderSegments(
                options: TotalSpendPeriod.allCases.map { ($0, $0.shortLabel) },
                selection: Binding(
                    get: { period },
                    set: { periodRawValue = $0.rawValue }
                ),
                height: 24,
                fontSize: 11,
                selectsOnPress: true
            )
            if projection.isEmpty {
                emptyState
            } else {
                TotalSpendRingContent(projection: projection)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .cardSurface()
        .animation(Motion.spring, value: periodRawValue)
        .animation(Motion.spring, value: metricRawValue)
    }

    /// A metric/period combination with nothing to show mirrors the history rows' unread rule —
    /// never a fabricated zero ring.
    private var emptyState: some View {
        Text(metric.emptyMessage)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
    }
}

/// The ring + legend body. Slices come ranked by the selected metric from `TotalSpend.projection`,
/// so the ring reads clockwise from 12 o'clock in the same order the legend reads top-down.
///
/// A period or metric switch **morphs** the arcs: each provider's slice slides and resizes to its
/// new share. Swift Charts' `SectorMark` can't do this — it matches sectors by array position when
/// animating, so any re-sort smears one provider's arc into another's color mid-morph (there is no
/// identity hook for sectors). The ring therefore draws its own sectors: one `RingSectorShape` per
/// provider, identity-keyed by kind, with the start/end angles as `animatableData`. SwiftUI animates
/// each provider's own arc, and the color can't swap because each arc view owns its provider's color.
/// The shape reproduces the SectorMark look — golden-ratio hole, hairline gaps, rounded sector
/// corners — so nothing changes visually at rest.
struct TotalSpendRingContent: View {
    let projection: TotalSpendProjection

    private static let ringDiameter: CGFloat = 104

    var body: some View {
        HStack(spacing: 18) {
            ring
            legend
        }
    }

    // MARK: - Ring

    /// Every slice is guaranteed at least this share of the circle, so a tiny provider next to a
    /// dominant one still shows a visible sliver instead of vanishing. Presentation-only — the
    /// legend and center keep the true amounts.
    private static let minimumSliceShare = 0.025

    private var ring: some View {
        ZStack {
            // Identity is the provider kind: a provider that exists in both states keeps its view,
            // so a switch animates that arc's angles. A provider entering or leaving fades in/out
            // (the default transition) while the survivors re-flow around it.
            ForEach(arcs) { arc in
                RingSectorShape(startFraction: arc.start, endFraction: arc.end)
                    .fill(TotalSpendPalette.color(for: arc.kind))
            }
            centerLabel
        }
        .frame(width: Self.ringDiameter, height: Self.ringDiameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        let center = formatValue(projection.centerValue, style: .full)
        switch projection.metric {
        case .cost:
            return String(localized: "Total cost \(center) across \(projection.slices.count) providers")
        case .tokens:
            return String(localized: "Total tokens \(center) across \(projection.slices.count) providers")
        case .costPerMtok:
            return String(localized: "Blended cost per megatoken \(center) across \(projection.slices.count) providers")
        }
    }

    private struct RingArc: Identifiable, Equatable {
        let kind: ProviderKind
        var start: Double
        var end: Double

        var id: String { kind.rawValue }
    }

    /// The ranked slices as cumulative ring fractions, with the minimum-sliver floor applied and the
    /// result renormalized so the ring always closes exactly.
    private var arcs: [RingArc] {
        let totalDisplay = projection.slices.reduce(0) { $0 + $1.displayAmount }
        guard totalDisplay > 0 else { return [] }
        let floored = projection.slices.map { max($0.displayAmount / totalDisplay, Self.minimumSliceShare) }
        let sum = floored.reduce(0, +)
        guard sum > 0 else { return [] }

        var cursor = 0.0
        return zip(projection.slices, floored).map { slice, share in
            let width = share / sum
            defer { cursor += width }
            return RingArc(kind: slice.kind, start: cursor, end: cursor + width)
        }
    }

    /// Quiet two-line center — short primary on top, unit underneath — so Cost/MTok (and big token
    /// totals) never force a long one-liner into the hole.
    private var centerLabel: some View {
        let center = MetricFormatter.totalSpendRingCenter(projection.centerValue, metric: projection.metric)
        let prefix = projection.slices.contains(where: \.estimated) ? "~" : ""
        return VStack(spacing: 1) {
            Text(prefix + center.primary)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(center.unit)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .hoverTooltip(formatValue(projection.centerValue, style: .full))
    }

    // MARK: - Legend

    /// Rows in the ring's ranked order (largest first), so scanning the ring clockwise from
    /// 12 o'clock matches reading the legend top-down.
    private var legend: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(projection.slices) { slice in
                legendRow(slice)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legendRow(_ slice: TotalSpendProjectedSlice) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(TotalSpendPalette.color(for: slice.kind))
                .frame(width: 8, height: 8)
            Text(slice.kind.displayName)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(1)
            if slice.estimated {
                Text(verbatim: "est.")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            // Tokens always abbreviate in the legend (12.4M), matching spend rows elsewhere —
            // `.full` would spill every digit. Cost modes keep cents via `.row` / `.full`.
            Text((slice.estimated ? "~" : "") + formatValue(slice.displayAmount, style: legendValueStyle))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// Legend amounts: tokens always abbreviated; dollar modes keep exact cents.
    private var legendValueStyle: MetricFormatter.Style {
        switch projection.metric {
        case .tokens: .row
        case .cost, .costPerMtok: .full
        }
    }

    private func formatValue(_ value: Double, style: MetricFormatter.Style) -> String {
        switch projection.metric {
        case .cost:
            return MetricFormatter.number(value, kind: .dollars, style: style)
        case .tokens:
            return MetricFormatter.number(value, kind: .count, style: style)
        case .costPerMtok:
            return MetricFormatter.costPerMtok(value, style: style)
        }
    }
}

/// Stable per-provider brand tints for the Total Spend ring and legend — the one place the app maps
/// a provider to a color, so the chart and legend always agree. Colors are keyed by provider kind
/// only (never by rank or position), so a provider keeps its color across period switches, re-sorts,
/// and launches. Brands whose color is plain black get adaptive near-black/near-white dynamic colors
/// so they read on both appearances.
enum TotalSpendPalette {
    private static let byKind: [ProviderKind: Color] = [
        .claude: hex(0xDE7356),                             // Claude terracotta
        .codex: hex(0x10A37F),                              // OpenAI green
        .cursor: dynamic(light: 0x13120A, dark: 0xF5F5F7),  // brand black, flipped near-white in dark mode
        .opencodeGo: dynamic(light: 0x6E6E73, dark: 0xAEAEB2),
        .grok: dynamic(light: 0x8E8E93, dark: 0x98989D),
        .antigravity: hex(0x4285F4),                        // Google blue
        .copilot: hex(0xA855F7),                            // Copilot purple
        .amp: hex(0xF34E3F),
        .capy: hex(0xF59E0B),                               // Capy amber
        .devin: hex(0x5856D6),
        .muse: hex(0x0A66FF),
        .zai: dynamic(light: 0x2D2D2D, dark: 0xD1D1D6)
    ]

    /// Deterministic backstop hues for a provider that ships without a palette entry — keyed off the
    /// kind (not rank), so the color holds steady across periods and launches.
    private static let fallback: [Color] = [
        hex(0x34C759), hex(0x5856D6), hex(0xFF2D55), hex(0xA2845E)
    ]

    static func color(for kind: ProviderKind) -> Color {
        if let brand = byKind[kind] { return brand }
        let stableHash = kind.rawValue.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return fallback[stableHash % fallback.count]
    }

    private static func hex(_ value: UInt32) -> Color {
        Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    /// A light/dark-adaptive color, for brands whose mark is pure black — invisible on a dark card
    /// unless flipped.
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                red: CGFloat((value >> 16) & 0xFF) / 255,
                green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}
