import SwiftUI

private struct SideDeckGraphiteWideKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var sideDeckGraphiteWide: Bool {
        get { self[SideDeckGraphiteWideKey.self] }
        set { self[SideDeckGraphiteWideKey.self] = newValue }
    }
}

/// Graphite's shared composition. Only the slot content belongs to a page.
struct SideDeckPageSkeleton<Hero: View, Strip: View, Main: View>: View {
    let wide: Bool
    @ViewBuilder var hero: () -> Hero
    @ViewBuilder var strip: () -> Strip
    @ViewBuilder var main: () -> Main
    let cards: [AnyView]

    var body: some View {
        GeometryReader { geo in
            if wide {
                let height = geo.size.height
                HStack(alignment: .top, spacing: 12) {
                    VStack(spacing: 12) {
                        hero().frame(height: min(520, max(130, height * 0.46)))
                            .accessibilityIdentifier("SideDeckGraphiteHero")
                        strip().accessibilityIdentifier("SideDeckGraphiteStrip")
                        main().frame(maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    ScrollView {
                        cardStack(minimum: max(72, (height - CGFloat(max(0, cards.count - 1)) * 12) / CGFloat(max(1, cards.count))))
                    }
                    .frame(width: (geo.size.width - 12) / 3)
                    .accessibilityIdentifier("SideDeckGraphiteStats")
                }
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        hero().frame(height: 180).accessibilityIdentifier("SideDeckGraphiteHero")
                        strip().accessibilityIdentifier("SideDeckGraphiteStrip")
                        main().frame(height: max(210, geo.size.height * 0.30))
                        cardStack(minimum: 92).accessibilityIdentifier("SideDeckGraphiteStats")
                    }
                    .padding(.bottom, 4)
                }
            }
        }
    }

    private func cardStack(minimum: CGFloat) -> some View {
        VStack(spacing: 12) {
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                card.frame(maxWidth: .infinity, minHeight: minimum, alignment: .center)
                    .sideDeckCard()
            }
        }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
        frame(maxWidth: .infinity, maxHeight: .infinity)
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
