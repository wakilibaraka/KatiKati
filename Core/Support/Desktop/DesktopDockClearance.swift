import CoreGraphics
import Foundation

/// KatiKati's side of the shared placement contract (`Vendor/WijetiBridge/WijetiBridge.swift`).
///
/// The rules themselves live in the vendored contract, so Wijeti and KatiKati cannot drift: this
/// type only adapts AppKit rectangles and `UserDefaults` keys to the Foundation values the contract
/// speaks. Dock II publishes its strip here; the desktop boxes and Wijeti's widgets both lay out in
/// the resulting work area, which is why a box and a widget can never end up in the same place.
enum DesktopDockClearance {
    /// Breathing room between a card and the dock's visible edge, identical in both apps.
    static var gap: Double { WidgetPlacementRules.defaultGap }

    // MARK: - Policy

    static func policy(raw: String?) -> DockClearance {
        raw.flatMap(DockClearance.init(rawValue:)) ?? .keepClear
    }

    static func overlap(raw: String?) -> WidgetOverlap {
        raw.flatMap(WidgetOverlap.init(rawValue:)) ?? .spread
    }

    static func policy(defaults: UserDefaults = .standard) -> DockClearance {
        policy(raw: defaults.string(forKey: DesktopCanvasConfig.dockClearanceKey))
    }

    static func overlap(defaults: UserDefaults = .standard) -> WidgetOverlap {
        overlap(raw: defaults.string(forKey: DesktopCanvasConfig.overlapKey))
    }

    // MARK: - Bands

    /// One band per dock strip. The edge is derived by the shared rules, so a bottom bar stays
    /// bottom whatever corner of the display it starts in, and an auto-hidden bar is marked as such
    /// instead of quietly reserving the whole desktop.
    static func band(
        frame: CGRect,
        displayUUID: String?,
        screenFrame: CGRect,
        autoHide: Bool,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) -> DockBand? {
        guard frame.width >= 1, frame.height >= 1, screenFrame.width >= 1, screenFrame.height >= 1
        else { return nil }
        let rect = bridge(frame)
        return DockBand(
            displayUUID: displayUUID ?? "",
            rect: rect,
            edge: WidgetPlacementRules.edge(for: rect, on: bridge(screenFrame)),
            autoHide: autoHide,
            updatedAt: updatedAt
        )
    }

    /// The usable desktop for desktop boxes and Wijeti widgets alike: the screen's visible frame
    /// trimmed clear of every visible dock band, or untouched when the user forced cards under the
    /// dock with the warning toast.
    static func workArea(
        visibleFrame: CGRect,
        screenFrame: CGRect,
        bands: [DockBand],
        policy: DockClearance
    ) -> CGRect {
        let area = WidgetPlacementRules.clearingDock(
            bridge(visibleFrame),
            screen: bridge(screenFrame),
            bands: bands,
            clearance: policy
        )
        return cg(area)
    }

    /// How many points the dock took out of `visibleFrame`. Quoted in logs and settings copy.
    static func reserve(visibleFrame: CGRect, workArea: CGRect) -> CGSize {
        CGSize(
            width: max(0, visibleFrame.width - workArea.width),
            height: max(0, visibleFrame.height - workArea.height)
        )
    }

    /// True when a card at `frame` would sit behind a visible dock strip.
    static func isCovered(
        _ frame: CGRect,
        screenFrame: CGRect,
        bands: [DockBand]
    ) -> Bool {
        WidgetPlacementRules.isCovered(bridge(frame), by: bands, on: bridge(screenFrame))
    }

    // MARK: - Rect conversion

    static func bridge(_ rect: CGRect) -> BridgeRect {
        BridgeRect(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        )
    }

    static func cg(_ rect: BridgeRect) -> CGRect {
        CGRect(
            x: CGFloat(rect.x),
            y: CGFloat(rect.y),
            width: CGFloat(rect.width),
            height: CGFloat(rect.height)
        )
    }
}
