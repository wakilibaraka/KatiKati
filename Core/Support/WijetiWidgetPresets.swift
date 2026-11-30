import CoreGraphics
import Foundation

/// One entry of the Wijeti preset catalog: a host widget KatiKati already draws, plus the look the
/// preset gives it. The catalog is the plan's aesthetic pack — four distinct looks, not four copies
/// of the default theme — and every id is the `id=` value of a `wijeti://add-widget` URL.
struct WijetiWidgetPreset: Identifiable, Equatable, Sendable {
    let id: String
    let kind: DesktopWidgetKind
    /// Localized at construction, like `addFeatureBox(kind:)` does, so the UI never re-resolves.
    let title: String
    /// The pack's look name ("Glass", "Paper", …), shown next to the title.
    let styleName: String
    let accentHex: String
    let material: DesktopBoxMaterialStyle
    let cornerRadius: CGFloat
    let size: CGSize

    /// The preset look layered over whatever appearance the box already had. Overwriting (rather
    /// than filling nil fields) is what makes a second install of the same preset converge instead
    /// of keeping an accent from an older pack.
    func appearance(appliedTo base: DesktopWidgetAppearance) -> DesktopWidgetAppearance {
        var updated = base
        updated.materialOverride = material
        updated.accentHex = accentHex
        updated.cornerRadiusOverride = cornerRadius
        return updated
    }
}

enum WijetiWidgetPresetCatalog {
    /// Ordered as the widget pane lists them.
    static let all: [WijetiWidgetPreset] = [
        WijetiWidgetPreset(
            id: "weather-glass",
            kind: .weather,
            title: String(localized: "Weather"),
            styleName: String(localized: "Glass"),
            accentHex: "#4EA8DE",
            material: .frostedGlass,
            cornerRadius: 22,
            size: CGSize(width: 270, height: 210)
        ),
        WijetiWidgetPreset(
            id: "vinyl-noir",
            kind: .music,
            title: String(localized: "Vinyl Music"),
            styleName: String(localized: "Vinyl"),
            accentHex: "#E05C86",
            material: .solidCard,
            cornerRadius: 18,
            size: CGSize(width: 260, height: 280)
        ),
        WijetiWidgetPreset(
            id: "clock-paper",
            kind: .clock,
            title: String(localized: "Clock"),
            styleName: String(localized: "Paper"),
            accentHex: "#C79A5B",
            material: .clearMinimal,
            cornerRadius: 12,
            size: CGSize(width: 250, height: 190)
        ),
        WijetiWidgetPreset(
            id: "glance-dusk",
            kind: .glance,
            title: String(localized: "Glance"),
            styleName: String(localized: "Dusk"),
            accentHex: "#7A6BFF",
            material: .tintedGlass,
            cornerRadius: 24,
            size: CGSize(width: 250, height: 210)
        )
    ]

    /// Lookup by the URL's `id` value. Case- and whitespace-tolerant, empty never resolves.
    static func preset(id: String) -> WijetiWidgetPreset? {
        let wanted = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return nil }
        return all.first { $0.id == wanted }
    }
}
