import SwiftUI

enum SideDeckWidgetSize {
    case compact, medium, large, full

    var padding: CGFloat {
        switch self {
        case .compact: return 8
        case .medium: return 12
        case .large: return 16
        case .full: return 20
        }
    }

    var radius: CGFloat { padding + 6 }
    var spacing: CGFloat { padding / 2 }

    func hairline(in scheme: ColorScheme) -> Color {
        Color.primary.opacity(scheme == .dark ? 0.16 : 0.10)
    }
}

/// The numbers and colours one `EdgeBarStyle` gives the whole edge bar (pill, tabs, buttons, flyout plates, note sheets), so
/// the bar and the content behind it never drift into two designs. Paper tokens reproduce the original look exactly.
struct EdgeStyleTokens {
    let style: EdgeBarStyle
    let isDark: Bool
    let reduceTransparency: Bool

    var isGlass: Bool { style == .liquidGlass }
    /// The poured body: dark in both appearances, white ink, one blob shape instead of a plate.
    var isFluid: Bool { style == .fluid }
    /// Real `glassEffect` only on macOS 26 and only when transparency is allowed; otherwise frosted material or a solid fill.
    var usesSystemGlass: Bool {
        guard isGlass, !reduceTransparency else { return false }
        if #available(macOS 26.0, *) { return true }
        return false
    }

    var ink: Color { isFluid ? .white : (isDark ? .white : Color(white: 0.08)) }
    var secondaryInk: Color { isFluid ? Color(white: 0.66) : (isDark ? Color(white: 0.68) : Color(white: 0.40)) }
    var rim: Color { Color.white.opacity(isFluid ? 0.22 : (isDark ? 0.16 : 0.55)) }
    var plateRadius: CGFloat { isGlass || isFluid ? Self.glassRadius : 20 }
    var shadow: Color { .black.opacity(isFluid ? 0.35 : (isGlass ? 0.18 : 0.22)) }
    /// Solid stand-in under Reduce Transparency.
    var solid: Color {
        isFluid ? Color(red: 0.07, green: 0.07, blue: 0.08)
                : (isDark ? Color(red: 0.16, green: 0.16, blue: 0.18) : Color(white: 0.96))
    }

    static let glassRadius: CGFloat = 26
    static let morphSpring = Animation.spring(response: 0.4, dampingFraction: 0.82)
}

private struct EdgeTokensKey: EnvironmentKey { static let defaultValue = EdgeBarStyle.paper }

/// SV-2: the Side Deck's appearance travels down the tree, so a card three views deep can colour itself without
/// every call site carrying the preset as a parameter.
private struct SideDeckStyleKey: EnvironmentKey { static let defaultValue = SideDeckStylePreset.vivid }
/// SV-5: the accent of the page being drawn. `nil` in the classic preset — and `nil` is what makes every card
/// draw exactly what it drew before this slice.
private struct SideDeckPageTintKey: EnvironmentKey { static let defaultValue: SideDeckRGB? = nil }

extension EnvironmentValues {
    var edgeBarStyle: EdgeBarStyle {
        get { self[EdgeTokensKey.self] }
        set { self[EdgeTokensKey.self] = newValue }
    }

    var sideDeckStyle: SideDeckStylePreset {
        get { self[SideDeckStyleKey.self] }
        set { self[SideDeckStyleKey.self] = newValue }
    }

    var sideDeckPageTint: SideDeckRGB? {
        get { self[SideDeckPageTintKey.self] }
        set { self[SideDeckPageTintKey.self] = newValue }
    }
}

/// SV-2: the one place a pure accent becomes a SwiftUI colour, so no view re-derives the conversion.
extension SideDeckRGB {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
}

/// GR-1: the graphite white ladder, converted once. Core stays SwiftUI-free, as `SideDeckStyle` promises.
extension SideDeckGraphite {
    static func color(_ level: Double) -> Color { Color(white: level) }
}

/// RS-2: the deck's shell — one owner for the panel's weight.
///
/// The deck painted `.regularMaterial` plus an ad-hoc tint inside its own view. The shell is the heaviest
/// surface in the deck, so it gets a type like every other surface: full-strength material, the theme's plate
/// tint, a 0.75 rim that becomes 1 pt at Increase Contrast, and a solid stand-in under Reduce Transparency —
/// the same ladder `EdgeGlassSurface` walks, one weight up from the cards.
struct SideDeckPanelSurface<S: Shape>: View {
    let shape: S
    var tint: Color? = nil
    var rimTint: Color? = nil
    @Environment(\.sideDeckStyle) private var preset
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let tokens = EdgeStyleTokens(style: .liquidGlass, isDark: scheme == .dark, reduceTransparency: reduceTransparency)
        ZStack {
            if preset == .graphite {
                // GR-3: the studio panel is an opaque charcoal field with one hairline and a slight top-to-bottom
                // shade, so the cards above it read as layers rather than as cut-outs.
                shape.fill(LinearGradient(
                    colors: [SideDeckGraphite.color(SideDeckGraphite.panelTop),
                             SideDeckGraphite.color(SideDeckGraphite.panelBottom)],
                    startPoint: .top, endPoint: .bottom))
            } else if reduceTransparency {
                shape.fill(tokens.solid)
                if let tint { shape.fill(tint.opacity(0.18)) }
            } else {
                shape.fill(.regularMaterial)
                if let tint { shape.fill(tint.opacity(scheme == .dark ? 0.34 : 0.24)) }
            }
        }
        .overlay(shape.stroke(preset == .graphite
                              ? SideDeckGraphite.color(SideDeckGraphite.panelStroke).opacity(contrast == .increased ? 2 : 1)
                              : (rimTint ?? tokens.rim),
                              lineWidth: contrast == .increased ? 1 : 0.75))
        .compositingGroup()
    }
}

/// RS-3: the rail's material, one weight heavier than the shell it sits on.
///
/// Apple's rule the rail used to break: never stack a lighter translucent surface on another. The rail is the
/// structural column, so it takes `.thickMaterial` and a deeper tint than the panel behind it, and a touch of
/// black so it never reads as a second light sheet floating on the glass.
struct SideDeckRailSurface<S: Shape>: View {
    let shape: S
    var tint: Color? = nil
    @Environment(\.sideDeckStyle) private var preset
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let tokens = EdgeStyleTokens(style: .liquidGlass, isDark: scheme == .dark, reduceTransparency: reduceTransparency)
        ZStack {
            // GR-1: in graphite the rail *is* the panel — its tiles are the surface, not a second plate on it.
            if preset == .graphite {
                Color.clear
            } else {
                if reduceTransparency {
                    shape.fill(tokens.solid)
                } else {
                    shape.fill(.thickMaterial)
                }
                if let tint { shape.fill(tint.opacity(scheme == .dark ? 0.34 : 0.22)) }
                shape.fill(Color.black.opacity(scheme == .dark ? 0.16 : 0.05))
                shape.stroke(tokens.rim, lineWidth: contrast == .increased ? 1 : 0.75)
            }
        }
        .compositingGroup()
    }
}

/// A glass surface in `shape`, tinted by `tint`: system Liquid Glass on macOS 26, frosted material below it, a solid fill under
/// Reduce Transparency. Always carries a hairline rim so it reads on any wallpaper.
struct EdgeGlassSurface<S: Shape>: View {
    let shape: S
    var tint: Color? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let t = EdgeStyleTokens(style: .liquidGlass, isDark: scheme == .dark, reduceTransparency: reduceTransparency)
        ZStack {
            if t.usesSystemGlass, #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(tint?.opacity(0.35)).interactive(false), in: shape)
            } else if reduceTransparency {
                shape.fill(t.solid)
                if let tint { shape.fill(tint.opacity(0.22)) }
            } else {
                shape.fill(.ultraThinMaterial)
                if let tint { shape.fill(tint.opacity(0.25)) }
            }
        }
        .overlay(shape.stroke(t.rim, lineWidth: 0.75))
        .compositingGroup()
        .shadow(color: t.shadow, radius: 8, y: 2)
        .allowsHitTesting(false)
    }
}
