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

    // MARK: - Placement

    /// Where a new box lands. `spread` asks the layout engine for a free slot; `stack` hands it an
    /// empty desktop, so every new box drops on the cascade origin the user asked for instead of
    /// hunting for a gap that keeps them apart.
    static func initialPlacement(
        existing: [CGRect],
        in workArea: CGRect,
        overlap: WidgetOverlap,
        size: CGSize = DesktopWidgetItem.defaultFolderSize,
        gap: CGFloat,
        edgeMargin: CGFloat
    ) -> CGRect {
        DesktopLayoutEngine.initialPlacement(
            existing: overlap == .stack ? [] : existing,
            size: size,
            visibleFrame: workArea,
            gap: gap,
            edgeMargin: edgeMargin
        )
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

/// What the two rows in Settings › Desktop Layout do, in one place.
///
/// `AppDelegate` calls this and the tests call the same thing, so the path that ships is the path
/// that is proven: both policies are written under the keys the layout and the bridge read, and a
/// forced mode that was just switched *on* is reported once, so the caller can raise the warning
/// toast exactly once. Re-selecting the mode already in force reports nothing.
struct DesktopPlacementSwitch {
    /// A forced mode the user just turned on.
    enum Warning: CaseIterable, Equatable {
        case behindDock
        case overlapping

        /// The sentence the toast says. This is the only copy for the warning — the localization
        /// key, the toast text and the string a test pins are the same lookup, so there is no
        /// second literal that can drift away from the catalog.
        var copy: String {
            switch self {
            case .behindDock: return String(localized: "Widgets can now sit behind Dock II")
            case .overlapping: return String(localized: "Widgets may now overlap each other")
            }
        }

        var symbol: String {
            switch self {
            case .behindDock: return "exclamationmark.triangle.fill"
            case .overlapping: return "square.stack.3d.down.right.fill"
            }
        }
    }

    struct Outcome: Equatable {
        /// At most one entry per forced mode, and only for a mode this call switched on.
        var warnings: [Warning] = []
        /// Exactly what the bridge publishes for the peer, built from the persisted values.
        var publication = WidgetLayoutPublication()
    }

    var defaults: UserDefaults = .standard

    func apply(dockClearance rawDock: String, overlap rawOverlap: String) -> Outcome {
        let wasBehindDock = DesktopDockClearance.policy(defaults: defaults) == .allowUnderDock
        let wasStacked = DesktopDockClearance.overlap(defaults: defaults) == .stack

        defaults.set(rawDock, forKey: DesktopCanvasConfig.dockClearanceKey)
        defaults.set(rawOverlap, forKey: DesktopCanvasConfig.overlapKey)

        let policy = DesktopDockClearance.policy(raw: rawDock)
        let overlap = DesktopDockClearance.overlap(raw: rawOverlap)
        var warnings: [Warning] = []
        if policy == .allowUnderDock, !wasBehindDock { warnings.append(.behindDock) }
        if overlap == .stack, !wasStacked { warnings.append(.overlapping) }

        return Outcome(
            warnings: warnings,
            publication: WidgetLayoutPublication(
                dockClearance: policy.rawValue,
                overlap: overlap.rawValue
            )
        )
    }
}

/// The step between a switch and the screen: every warning is presented with its own copy, symbol
/// and dwell time. `AppDelegate` hands in its `ShortcutToastPresenter`, and the tests hand in the
/// same real presenter, so the call that is checked is the call that ships.
enum DesktopPlacementToast {
    static func present(
        _ warnings: [DesktopPlacementSwitch.Warning],
        seconds: TimeInterval = 2.6,
        to show: (_ copy: String, _ symbol: String, _ seconds: TimeInterval) -> Void
    ) {
        for warning in warnings {
            show(warning.copy, warning.symbol, seconds)
        }
    }
}
