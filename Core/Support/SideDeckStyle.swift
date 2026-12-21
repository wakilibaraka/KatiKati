import Foundation

/// SV-1: the Side Deck's appearance preset. `classic` is the deck exactly as it shipped — neutral glass, the
/// system accent on plates, no page colour. `vivid` is the new default: one accent per page over the same
/// glass, the same geometry and the same Dock clearance. Both presets share every measurement in
/// `SideDeckMetrics`, so this type can only ever change colour.
enum SideDeckStylePreset: String, CaseIterable, Codable, Sendable {
    /// GR-1: the dark studio panel — charcoal surfaces laid on one another, hairline strokes, a light-weight
    /// display number and an icon rail whose selected tile is a lit plate. This is the deck's default look.
    case graphite
    case vivid
    case classic

    /// Absence of the key means `graphite`: the new look is the default for fresh and existing installs, and the
    /// older presets are opt-outs rather than migrations.
    static func stored(in defaults: UserDefaults = .standard) -> SideDeckStylePreset {
        defaults.string(forKey: SideDeckConfig.defaultsKey + ".stylePreset")
            .flatMap(SideDeckStylePreset.init(rawValue:)) ?? .graphite
    }

    var title: String {
        switch self {
        case .graphite: return String(localized: "Graphite")
        case .vivid: return String(localized: "Vivid")
        case .classic: return String(localized: "Classic")
        }
    }
}

/// GR-1: the graphite palette, as white levels in sRGB. The deck is dark by design — it does not follow the
/// system appearance — so these are absolute values rather than light/dark pairs, and every surface is a step on
/// one ladder (panel < rail tile < card) instead of a differing material weight.
enum SideDeckGraphite {
    /// The panel itself: near-black charcoal, the tone the whole deck sits on.
    static let panel: Double = 0.085
    /// A card: one clear step up from the panel, so a card is a surface, not a wash.
    static let card: Double = 0.135
    /// The selected rail tile.
    static let tile: Double = 0.19
    /// Hover on an unselected rail tile.
    static let tileHover: Double = 0.10
    /// Hairline strokes: bright enough to draw a card's edge on charcoal, never a border.
    static let stroke: Double = 0.09
    static let panelStroke: Double = 0.055
    /// Ink steps: primary, secondary, caption.
    static let ink: Double = 0.98
    static let secondaryInk: Double = 0.62
    static let tertiaryInk: Double = 0.42
    /// A card corner: the studio panel's radius, larger than the glass preset's.
    static let radius: CGFloat = 22
    /// GR-3: the panel's vertical shade — the studio surface reads with a little depth, lighter at the top.
    static let panelTop: Double = 0.10
    static let panelBottom: Double = 0.075
    /// GR-3: the card's top-lit gradient, one step above the panel from top to bottom.
    static let cardTop: Double = 0.16
    static let cardBottom: Double = 0.115
    /// GR-3: the one rhythm every Graphite page shares — gap between blocks and padding inside a card.
    static let spacing: CGFloat = 12
    static let cardPadding: CGFloat = 14

}

/// One accent, in straight sRGB components so Core stays AppKit- and SwiftUI-free and the table below is
/// testable without a view. Views turn these into `Color(red:green:blue:)`.
struct SideDeckRGB: Equatable, Sendable {
    let r: Double
    let g: Double
    let b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    var isInRange: Bool {
        [r, g, b].allSatisfy { $0 >= 0 && $0 <= 1 }
    }

    /// Moves `amount` of the way toward `other`, clamped to a valid component range.
    func mixed(with other: SideDeckRGB, amount: Double) -> SideDeckRGB {
        let t = min(max(amount, 0), 1)
        return SideDeckRGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }
}

/// SV-2: the deck's colour, as a pure function of the preset, the page and the appearance.
///
/// The accent is only ever used as a low-opacity fill (card wash, selection plate, header capsule) or as a
/// small glyph, so contrast is carried by the glass and the ink underneath, not by the accent. `classic`
/// returns no accent at all — every consumer treats `nil` as "draw exactly what the deck drew before".
struct SideDeckTheme: Equatable, Sendable {
    var preset: SideDeckStylePreset
    var isDark: Bool

    static let vividLight = SideDeckTheme(preset: .vivid, isDark: false)
    static let classicLight = SideDeckTheme(preset: .classic, isDark: false)

    var isVivid: Bool { preset == .vivid }
    /// GR-1: the graphite deck paints its own dark surfaces, so "is dark" is not a system fact here.
    var isGraphite: Bool { preset == .graphite }

    /// The page's accent, or nil in the classic preset. Graphite keeps one accent per page for glyphs, the
    /// selected rail tile and the one chart on the page — the studio panel's blue/orange, not a wash.
    func accent(for tab: SideDeckTab) -> SideDeckRGB? {
        switch preset {
        case .classic: return nil
        case .graphite: return SideDeckAccents.graphite(tab)
        case .vivid: return SideDeckAccents.vivid(tab).resolved(dark: isDark)
        }
    }

    /// The wash a card in this page wears. 0 in classic, so `EdgeGlassSurface` is called with no tint and
    /// draws byte-for-byte what it drew before this slice.
    func cardTint(for tab: SideDeckTab) -> Double {
        isVivid ? (isDark ? SideDeckAccents.cardTintDark : SideDeckAccents.cardTintLight) : 0
    }

    /// The selection plate behind a rail item, page-dock tab or header control. One value for the whole deck:
    /// the plate is coloured by the destination it selects, not by the page currently open.
    var plateTint: Double {
        isVivid ? (isDark ? SideDeckAccents.plateTintDark : SideDeckAccents.plateTintLight) : 0
    }

    /// The body wash under the whole panel, so a page reads as its domain before a single card is drawn.
    var panelTint: Double {
        isVivid ? (isDark ? SideDeckAccents.panelTintDark : SideDeckAccents.panelTintLight) : 0
    }

    /// GR-1: graphite never washes a page — the panel is one charcoal field and the cards do the separating —
    /// so this is zero, even though the page keeps its accent for glyphs and its one chart.
}

extension SideDeckRGB {
    /// Dark mode lifts the accent a little: a saturated fill that reads on white glass disappears into a
    /// dark one, and the lift is the only per-appearance change the table needs.
    func resolved(dark: Bool) -> SideDeckRGB {
        dark ? mixed(with: SideDeckRGB(1, 1, 1), amount: 0.16) : self
    }
}

extension SideDeckAccents {
    /// GR-1: the studio panel's accents — one saturated hue per page, used for the selected tile's glyph, the
    /// small caps icon in a card header and the page's one chart. Nothing is tinted at fill strength.
    static func graphite(_ tab: SideDeckTab) -> SideDeckRGB {
        switch tab {
        case .home: return SideDeckRGB(1.00, 0.72, 0.38)
        case .dashboard: return SideDeckRGB(0.42, 0.66, 1.00)
        case .windows: return SideDeckRGB(0.44, 0.62, 1.00)
        case .notifications: return SideDeckRGB(1.00, 0.55, 0.42)
        case .downloads: return SideDeckRGB(0.36, 0.86, 0.66)
        case .storage: return SideDeckRGB(0.62, 0.58, 1.00)
        case .weather: return SideDeckRGB(0.45, 0.70, 1.00)
        case .dictionary: return SideDeckRGB(0.55, 0.78, 1.00)
        case .translation: return SideDeckRGB(0.54, 0.89, 0.72)
        case .aiMissionControl: return SideDeckRGB(0.72, 0.52, 1.00)
        case .quickAccess: return SideDeckRGB(1.00, 0.62, 0.36)
        case .layouts: return SideDeckRGB(0.45, 0.75, 0.98)
        case .emoji: return SideDeckRGB(1.00, 0.80, 0.35)
        case .clipboard: return SideDeckRGB(0.36, 0.84, 0.80)
        case .tendedero: return SideDeckRGB(0.95, 0.55, 0.75)
        case .scratchpad: return SideDeckRGB(0.70, 0.70, 0.78)
        case .markets: return SideDeckRGB(0.42, 0.88, 0.55)
        }
    }
}

/// SV-2: one accent per page. Weather keeps the sky/amber it already wears, Windows cobalt/violet,
/// Notifications coral/rose, Downloads emerald/cyan, Storage indigo, and the tool pages take the quieter
/// leftovers so no two neighbours share a colour.
enum SideDeckAccents {
    static let cardTintLight: Double = 0.10
    static let cardTintDark: Double = 0.16
    static let plateTintLight: Double = 0.22
    static let plateTintDark: Double = 0.30
    static let panelTintLight: Double = 0.05
    static let panelTintDark: Double = 0.09

    /// The page's accent, before the appearance lift.
    static func vivid(_ tab: SideDeckTab) -> SideDeckRGB {
        switch tab {
        case .home: return SideDeckRGB(0.98, 0.66, 0.30)          // amber
        case .dashboard: return SideDeckRGB(0.53, 0.42, 0.98)      // violet
        case .windows: return SideDeckRGB(0.36, 0.45, 0.98)        // cobalt
        case .notifications: return SideDeckRGB(0.98, 0.42, 0.48)  // coral
        case .downloads: return SideDeckRGB(0.20, 0.78, 0.62)      // emerald
        case .storage: return SideDeckRGB(0.46, 0.42, 0.92)        // indigo
        case .weather: return SideDeckRGB(0.97, 0.68, 0.28)        // amber
        case .dictionary: return SideDeckRGB(0.42, 0.72, 0.98)     // sky
        case .translation: return SideDeckRGB(0.16, 0.72, 0.44)
        case .aiMissionControl: return SideDeckRGB(0.72, 0.42, 0.98)
        case .quickAccess: return SideDeckRGB(0.98, 0.55, 0.32)    // ember
        case .layouts: return SideDeckRGB(0.35, 0.72, 0.95)
        case .emoji: return SideDeckRGB(0.98, 0.78, 0.30)
        case .clipboard: return SideDeckRGB(0.30, 0.80, 0.72)
        case .tendedero: return SideDeckRGB(0.90, 0.50, 0.72)
        case .scratchpad: return SideDeckRGB(0.62, 0.62, 0.74)
        case .markets: return SideDeckRGB(0.35, 0.80, 0.45)
        }
    }
}

/// SV-7: the edge control strip's arithmetic, pure so the gauge and the tests agree without a window.
///
/// The strip is a second column inside the deck window — never a floating window and never a pointer
/// monitor — so it costs nothing while the deck is closed. It is only offered when the panel actually has
/// room for a 44 pt column beside a two-column bento grid, and it is a `vivid` affordance.
enum SideDeckEdgeControls {
    static let stripWidth: CGFloat = 44
    static let stripGap: CGFloat = 10
    /// The content width below which the strip is not offered at all (the plan's two-column floor).
    static let minimumContentWidth: CGFloat = SideDeckConfig.twoColumnMinimum
    static let meterHeight: CGFloat = 92

    /// Whether the strip is drawn at all: opted in, vivid, and the panel has the room.
    static func shows(preset: SideDeckStylePreset, enabled: Bool, panelWidth: CGFloat,
                      identityStrip: Bool = false, labeledRail: Bool = false) -> Bool {
        guard preset != .classic, enabled else { return false }
        let content = panelWidth - SideDeckMetrics.chromeWidth(labeledRail: labeledRail)
            - (identityStrip ? SideDeckMetrics.identityStripChromeWidth : 0)
        return content >= minimumContentWidth
    }

    /// The fill of a gauge: a level outside 0…1 is clamped, never drawn past its track.
    static func fill(_ level: Double) -> Double { min(max(level, 0), 1) }

    /// 0…100 for the readout under a gauge.
    static func percent(_ level: Double) -> Int { Int((fill(level) * 100).rounded()) }

    /// One keyboard-free nudge: 5 % a step, 1 % when fine.
    static func stepped(_ level: Double, direction: Int, fine: Bool = false) -> Double {
        let step = fine ? 0.01 : 0.05
        return fill(level + Double(direction) * step)
    }

    /// The badge the strip shows under the mute button. `silent` is the real system mute — this deck has no
    /// Focus source, so it never claims one.
    enum Badge: Equatable, Sendable {
        case silent
        case mutedDisplay
        case none
    }

    static func badge(systemMuted: Bool, displayVolume: Double?) -> Badge {
        if systemMuted { return .silent }
        if let displayVolume, fill(displayVolume) <= 0.001 { return .mutedDisplay }
        return .none
    }
}

/// SV-10: the six-hour curve's geometry, pure so the flat-forecast case is a value a test can assert instead of a
/// look someone has to recognise. A forecast where every hour is the same degree draws a straight line along the
/// baseline; the view adds the dots that keep that line reading as data rather than as a divider.
enum SideDeckWeatherCurveGeometry {
    static func points(in size: CGSize, temperatures: [Double]) -> [CGPoint] {
        guard !temperatures.isEmpty else { return [] }
        let low = temperatures.min() ?? 0
        let span = max(1, (temperatures.max() ?? 1) - low)
        return temperatures.enumerated().map { index, value in
            CGPoint(x: size.width * (CGFloat(index) + 0.5) / CGFloat(temperatures.count),
                    y: size.height * (1 - CGFloat((value - low) / span)))
        }
    }
}

/// SV-6: the deck's Weather Style/Layout selection, read and written through the keys the rest of the app
/// already uses.
///
/// The Weather page and the Dashboard hero card switch style with `@AppStorage`, which is the reactive read of
/// the very same defaults — this type is the stored contract behind it, so the deck and the standalone weather
/// surfaces can never drift onto different keys or different fallbacks, and the persistence is testable without
/// a view. An install that has never chosen a style reads `scene` / `fullScreen`, the app's own defaults.
enum SideDeckWeatherStyle {
    static var heroKey: String { WeatherHeroStyle.storageKey }
    static var layoutKey: String { WeatherLayoutPreset.storageKey }
    static let defaultHero: WeatherHeroStyle = .scene
    static let defaultLayout: WeatherLayoutPreset = .fullScreen

    static func hero(in defaults: UserDefaults = .standard) -> WeatherHeroStyle {
        defaults.string(forKey: heroKey).flatMap(WeatherHeroStyle.init(rawValue:)) ?? defaultHero
    }

    static func layout(in defaults: UserDefaults = .standard) -> WeatherLayoutPreset {
        defaults.string(forKey: layoutKey).flatMap(WeatherLayoutPreset.init(rawValue:)) ?? defaultLayout
    }

    static func write(hero: WeatherHeroStyle, layout: WeatherLayoutPreset, to defaults: UserDefaults = .standard) {
        defaults.set(hero.rawValue, forKey: heroKey)
        defaults.set(layout.rawValue, forKey: layoutKey)
    }
}
