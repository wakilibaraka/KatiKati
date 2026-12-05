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
            let statsWidth = max(0, (geo.size.width - 12) / 3)
            let workWidth = wide ? max(0, geo.size.width - statsWidth - 12) : geo.size.width
            ScrollView {
                if wide {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 12) {
                            top(availableHeight: geo.size.height)
                            workspace
                        }
                        .frame(width: workWidth)
                        .environment(\.sideDeckGraphiteFlowWidth, workWidth)
                        cardStack.frame(width: statsWidth)
                            .environment(\.sideDeckGraphiteFlowWidth, statsWidth)
                    }
                } else {
                    VStack(spacing: 12) {
                        top(availableHeight: geo.size.height)
                        if featuredHero { workspace }
                        cardStack
                        if !featuredHero { workspace }
                    }
                    .environment(\.sideDeckGraphiteFlowWidth, workWidth)
                }
            }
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
        VStack(spacing: 12) {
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

struct SideDeckGraphiteHero: View {
    let tab: SideDeckTab
    let value: Text
    var detail: Text? = nil
    @Environment(\.sideDeckPageTint) private var tint

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(verbatim: tab.title) } icon: {
                Image(systemName: tab.symbol).foregroundStyle(tint?.color ?? .secondary)
            }
            .font(.headline)
            value.font(.system(size: 48, weight: .light, design: .rounded))
                .lineLimit(2).minimumScaleFactor(0.45).monospacedDigit()
            detail?.font(.callout).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(20)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
        .sideDeckCard()
    }
}

struct SideDeckGraphiteMetric: View {
    let label: Text
    let value: Text

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            label.font(.caption).foregroundStyle(.secondary)
            value.font(.system(size: 25, weight: .light, design: .rounded))
                .lineLimit(2).minimumScaleFactor(0.65).monospacedDigit()
        }
        .padding(14)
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
