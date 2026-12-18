import SwiftUI

private struct SideDeckGraphiteWideKey: EnvironmentKey { static let defaultValue = false }
private struct SideDeckGraphiteFlowWidthKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    var sideDeckGraphiteWide: Bool {
        get { self[SideDeckGraphiteWideKey.self] }
        set { self[SideDeckGraphiteWideKey.self] = newValue }
    }

    var sideDeckGraphiteFlowWidth: CGFloat? {
        get { self[SideDeckGraphiteFlowWidthKey.self] }
        set { self[SideDeckGraphiteFlowWidthKey.self] = newValue }
    }
}

/// GR-3: one type scale for every Graphite page, so no page prints its own reading at its own size.
/// The fonts live in the app target (Core stays SwiftUI-free); the numbers and rhythm live in
/// `SideDeckGraphite`, so this extension only names the steps.
extension SideDeckGraphite {
    /// The hero's primary reading: light, rounded, large — 44 pt in a wide deck, 34 pt in the 400 pt one.
    static func heroFont(wide: Bool) -> Font {
        .system(size: wide ? 44 : 34, weight: .light, design: .rounded)
    }
    /// A stat card's reading.
    static let metricFont = Font.system(size: 25, weight: .light, design: .rounded)
    /// A card title or a compact label over a control.
    static let cardTitleFont = Font.system(size: 12, weight: .semibold)
    /// The sentence under a hero reading.
    static let heroDetailFont = Font.system(size: 12)
    /// Small caps over a reading (strip cells, hero eyebrow, card headers).
    static let eyebrowFont = Font.system(size: 9, weight: .heavy, design: .monospaced)
    /// Timestamps and metadata.
    static let metaFont = Font.system(size: 10, design: .monospaced)
    /// The secondary reading beside a hero number.
    static let valueFont = Font.system(size: 13, weight: .semibold, design: .rounded)
}

/// GR-3: the one card header. A small accent glyph, a tracked small-caps title and an optional trailing
/// control, so every stat card in Graphite starts the same way.
struct SideDeckCardHeader: View {
    let title: Text
    var symbol: String? = nil
    var trailing: AnyView? = nil
    @Environment(\.sideDeckPageTint) private var tint

    init(_ title: Text, symbol: String? = nil, trailing: AnyView? = nil) {
        self.title = title
        self.symbol = symbol
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint?.color ?? Color.secondary)
                    .accessibilityHidden(true)
            }
            title
                .font(SideDeckGraphite.eyebrowFont)
                .textCase(.uppercase)
                .kerning(0.6)
                .foregroundStyle(Color.primary.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if let trailing { trailing }
        }
    }
}

/// Graphite's shared composition. Only the slot content belongs to a page.
struct SideDeckPageSkeleton<Hero: View, Strip: View, Main: View>: View {
    let wide: Bool
    var featuredHero = false
    var workspaceMinHeight: CGFloat = 0
    @ViewBuilder var hero: () -> Hero
    @ViewBuilder var strip: () -> Strip
    @ViewBuilder var main: () -> Main
    let cards: [AnyView]

    var body: some View {
        GeometryReader { geo in
            let gap = SideDeckGraphite.spacing
            let statsWidth = max(0, (geo.size.width - gap) / 3)
            let workWidth = wide ? max(0, geo.size.width - statsWidth - gap) : geo.size.width
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: gap) {
                        VStack(spacing: gap) {
                            top(availableHeight: geo.size.height)
                            workspace
                        }
                        .frame(width: workWidth)
                        .environment(\.sideDeckGraphiteFlowWidth, workWidth)
                        cardStack.frame(width: statsWidth)
                            .environment(\.sideDeckGraphiteFlowWidth, statsWidth)
                    }
                } else {
                    VStack(spacing: gap) {
                        top(availableHeight: geo.size.height)
                        if featuredHero { workspace }
                        cardStack
                        if !featuredHero { workspace }
                    }
                    .environment(\.sideDeckGraphiteFlowWidth, workWidth)
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder private func top(availableHeight: CGFloat) -> some View {
        hero()
            .frame(minHeight: featuredHero ? (wide ? min(350, max(215, availableHeight * 0.36)) : 168) : 118)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("SideDeckGraphiteHero")
        strip()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("SideDeckGraphiteStrip")
    }

    private var workspace: some View {
        main().frame(minHeight: workspaceMinHeight, alignment: .top)
    }

    private var cardStack: some View {
        VStack(spacing: SideDeckGraphite.spacing) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                card.frame(maxWidth: .infinity, alignment: .topLeading)
                    .sideDeckCard()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SideDeckGraphiteStats")
    }
}

/// Reusable list content can keep its own scroller in a flyout and use the page scroller in Graphite.
struct SideDeckPageFlow<Content: View>: View {
    @Environment(\.sideDeckGraphiteFlowWidth) private var flowWidth
    @ViewBuilder var content: () -> Content

    var body: some View {
        if flowWidth != nil { content() }
        else { ScrollView { content() } }
    }
}

/// GR-3: the metric hero — an eyebrow naming the page, the primary reading in the shared hero type, and
/// one supporting line. Every page whose hero is a number uses this, so they cannot drift apart.
struct SideDeckGraphiteHero: View {
    let tab: SideDeckTab
    let value: Text
    var detail: Text? = nil
    @Environment(\.sideDeckPageTint) private var tint
    @Environment(\.sideDeckGraphiteWide) private var wide

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint?.color ?? Color.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: tab.title)
                    .font(SideDeckGraphite.eyebrowFont)
                    .textCase(.uppercase)
                    .kerning(0.6)
                    .foregroundStyle(Color.primary.opacity(0.7))
            }
            value
                .font(SideDeckGraphite.heroFont(wide: wide))
                .lineLimit(2).minimumScaleFactor(0.45).monospacedDigit()
                .foregroundStyle(.primary)
            if let detail {
                detail
                    .font(SideDeckGraphite.heroDetailFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .sideDeckCard()
    }
}

/// GR-3: one stat card body. The label is the shared small-caps eyebrow and the value the shared metric
/// type, so a metric card and a hand-built card read as one family.
struct SideDeckGraphiteMetric: View {
    let label: Text
    let value: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            label
                .font(SideDeckGraphite.eyebrowFont)
                .textCase(.uppercase)
                .kerning(0.6)
                .foregroundStyle(Color.primary.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            value
                .font(SideDeckGraphite.metricFont)
                .lineLimit(2).minimumScaleFactor(0.65).monospacedDigit()
        }
        .padding(SideDeckGraphite.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func sideDeckGraphiteWorkspace() -> some View {
        frame(maxWidth: .infinity, alignment: .topLeading)
            .sideDeckCard()
    }
}

/// The thin band under a page's hero: the page's own series (hours, volumes, transfers, activity),
/// laid out as hairline-separated cells on one card — never a chart invented to fill the slot.
struct SideDeckPageStrip<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 0) {
            content
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sideDeckCard(radius: SideDeckWidgetSize.compact.radius)
    }
}

/// One cell of a page strip: a tiny label over its reading, with a hairline rule between cells.
struct SideDeckStripCell: View {
    let label: Text
    let value: Text
    var accent: Color? = nil
    var showsRule = true

    var body: some View {
        HStack(spacing: 0) {
            if showsRule {
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 1, height: 20)
                    .padding(.trailing, 8)
            }
            VStack(alignment: .leading, spacing: 2) {
                label
                    .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                value
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent ?? .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 6)
        }
    }
}
