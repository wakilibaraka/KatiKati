import CoreGraphics
import Foundation

// Phase 8b-7 — pure geometry for the notch surface (KatiKati's adapter around the vendored boring.notch
// window and shape; see Vendor/boring.notch).
//
// boring.notch derives the closed-notch size from `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` /
// `safeAreaInsets.top` and falls back to a fixed size on Macs without a notch. This is that rule as a
// pure function (no NSScreen), so a real notch, a notch-less display (fake notch) and odd inputs are
// unit-tested. Dual-compiled.

struct NotchMetrics: Equatable {
    /// Size of the closed notch capsule (the black area flush with the top edge).
    var closedSize: CGSize
    /// `true` when the screen has real notch hardware; `false` means the notch is drawn as a fake pill.
    var hasHardwareNotch: Bool
    /// Hardware camera & sensor keepout area within the closed notch coordinates.
    var cameraKeepoutBox: CGRect

    /// Full physical cutout width (`closedSize.width` when hardware notch present, else `0`).
    /// Prevents header items and resting wings from sitting behind the widened bezel cutout.
    var hardwareCutoutWidth: CGFloat {
        hasHardwareNotch ? max(cameraKeepoutBox.width, closedSize.width) : 0
    }

    init(closedSize: CGSize, hasHardwareNotch: Bool, cameraKeepoutBox: CGRect = .zero) {
        self.closedSize = closedSize
        self.hasHardwareNotch = hasHardwareNotch
        self.cameraKeepoutBox = cameraKeepoutBox
    }
}

enum NotchGeometry {
    /// Default closed width when the real width can't be derived (matches the common 14"/16" notch).
    static let fallbackNotchWidth: CGFloat = 185
    /// The fake notch's height when the menu-bar height is unknown.
    static let fallbackHeight: CGFloat = 24
    /// The open (expanded) notch size.
    static let openSize = NotchLayoutSpec.openSize
    /// The compact panel's open size (the `classic` skin). Width stays the historical 480 pt so saved
    /// layouts and the preset's identity do not move; the height grows to the reference 190 pt because the
    /// pages now reflow at native type (plan 1.5b) instead of being scaled to fit 142.5 pt.
    static let classicOpenSize = CGSize(width: 480, height: 190)

    static let dynamicIslandOpenSize = openSize
    static let dynamicIslandPreviewSize = openSize
    static let liquidOpenSize = CGSize(width: 440, height: 152)
    /// FunNotch's own panel: the reference 640×190, so its two-row grid keeps the
    /// proportions the ported layout was designed against.
    /// Tall enough for two rows of real tiles: at 0.85 (the Compact size preset) a
    /// 210 pt panel leaves ~46 pt a row, which clips every tile that carries a meter.
    static let funNotchOpenSize = CGSize(width: 660, height: 236)

    /// Room each side of the camera cutout for the FunNotch ear strip. FunNotch's
    /// closed notch is wider than the cutout on purpose: a 12.5 pt ear (what the
    /// hardware notch leaves) fits no widget at all.
    static let funNotchEarBudget: CGFloat = 96

    /// The closed FunNotch capsule: the cutout plus one ear budget each side, or
    /// the plain capsule on a display without a notch.
    static func funNotchClosedSize(metrics: NotchMetrics) -> CGSize {
        let cutout = metrics.hardwareCutoutWidth
        guard metrics.hasHardwareNotch, cutout > 0 else {
            return CGSize(width: metrics.closedSize.width + 24, height: metrics.closedSize.height)
        }
        return CGSize(width: cutout + 2 * funNotchEarBudget,
                      height: metrics.closedSize.height)
    }

    static func openSize(for skin: LiveIslandSkin) -> CGSize {
        switch skin {
        case .liquid: return liquidOpenSize
        case .boring: return openSize
        case .classic: return classicOpenSize
        case .dynamicIsland: return dynamicIslandOpenSize
        case .funNotch: return funNotchOpenSize
        case .workspace: return CGSize(width: 720, height: 254)
        case .lintel: return CGSize(width: 536, height: 198)
        case .spacious: return CGSize(width: 820, height: 292)
        }
    }

    /// Silhouette the Settings/guide demo draws: the skin's open panel, or the closed capsule.
    static func previewSize(for skin: LiveIslandSkin, expanded: Bool) -> CGSize {
        guard expanded else {
            return CGSize(width: NotchDesignSpec.fallbackClosedWidth, height: NotchDesignSpec.fallbackClosedHeight)
        }
        return openSize(for: skin)
    }
    /// Extra width the closed notch grows by on each side to show the live activity.
    static let sneakSide: CGFloat = 64

    /// - Parameters:
    ///   - screenWidth: `screen.frame.width`.
    ///   - safeAreaTop: `screen.safeAreaInsets.top` (> 0 on a notched display).
    ///   - auxLeftWidth / auxRightWidth: `auxiliaryTopLeftArea?.width` / `auxiliaryTopRightArea?.width`.
    ///   - menuBarHeight: `frame.maxY - visibleFrame.maxY`, used as the fake-notch height.
    static func metrics(screenWidth: CGFloat, safeAreaTop: CGFloat, auxLeftWidth: CGFloat?, auxRightWidth: CGFloat?, menuBarHeight: CGFloat) -> NotchMetrics {
        NotchDesignSpec.resolve(
            screenWidth: screenWidth,
            safeAreaTop: safeAreaTop,
            auxLeftWidth: auxLeftWidth,
            auxRightWidth: auxRightWidth,
            menuBarHeight: menuBarHeight
        )
    }

    /// Panel frame (AppKit bottom-left coordinates) for a notch of `size`, top-centred on `screenFrame`.
    static func panelFrame(size: CGSize, in screenFrame: CGRect) -> CGRect {
        CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Width of the closed capsule including the activity "sneak" on both sides.
    static func closedCapsuleSize(_ metrics: NotchMetrics, showsActivity: Bool) -> CGSize {
        CGSize(width: metrics.closedSize.width + (showsActivity ? sneakSide * 2 : 0), height: metrics.closedSize.height)
    }

    /// Liquid's base capsule before activity ears: hardware cut-out on a notched display, or the floating pill.
    static let liquidBaseSize = CGSize(width: 148, height: 28)

    /// One source for Liquid's resting capsule size: drawing, hover hit box and click routing must match.
    static func liquidRestingSize(_ metrics: NotchMetrics, showsActivity: Bool) -> CGSize {
        let base = metrics.hasHardwareNotch ? metrics.closedSize : liquidBaseSize
        return CGSize(width: base.width + (showsActivity ? sneakSide * 2 : 0), height: base.height)
    }

    /// Backing `NSPanel` size for any skin: full stage while expanded, compact (`<= 60 pt` tall) while closed
    /// so a `CAMetalLayer` or non-activating panel never sits over app toolbars below the menu bar.
    static func stageSize(
        for skin: LiveIslandSkin,
        isExpanded: Bool,
        isWide: Bool,
        metrics: NotchMetrics,
        closedSize: CGSize,
        openSize: CGSize,
        hasCompactActivity: Bool = true
    ) -> CGSize {
        switch skin {
        case .liquid:
            if isExpanded {
                return CGSize(width: max(600, openSize.width + 160), height: openSize.height + 80)
            }
            let base = Self.liquidRestingSize(metrics, showsActivity: false)
            let width = isWide
                ? openSize.width
                : (hasCompactActivity ? max(closedSize.width, base.width + 140) : base.width + 12)
            let height = min(60, base.height + (hasCompactActivity ? 16 : 6))
            return CGSize(width: width, height: height)
        case .dynamicIsland:
            if isExpanded {
                return CGSize(width: max(560, openSize.width + 64), height: max(240, openSize.height + 50))
            }
            let width = isWide ? openSize.width : max(closedSize.width, 340)
            let height = min(60, max(44, metrics.closedSize.height + 16))
            return CGSize(width: width, height: height)
        case .funNotch:
            // A FunNotch closed notch is the capsule plus the ear strip, never taller
            // than 60 pt; open it is the full grid panel.
            if isExpanded { return openSize }
            let width = isWide ? openSize.width : max(closedSize.width, metrics.closedSize.width)
            let height = min(FunNotchEarPolicy.maxClosedHeight, max(closedSize.height, metrics.closedSize.height + 8))
            return CGSize(width: width, height: height)
        case .boring, .classic, .workspace, .lintel, .spacious:
            return isExpanded ? openSize : closedSize
        }
    }

    /// Backing `NSPanel` frame on `screenBounds` for the given skin and expansion state.
    static func stageFrame(
        for skin: LiveIslandSkin,
        isExpanded: Bool,
        isWide: Bool,
        metrics: NotchMetrics,
        closedSize: CGSize,
        openSize: CGSize,
        screenBounds: CGRect,
        topInset: CGFloat,
        menuBarHeight: CGFloat,
        hasCompactActivity: Bool = true,
        attached: Bool = false,
        visibleBottom: CGFloat? = nil
    ) -> CGRect {
        let size = NotchLayoutSpec.fit(stageSize(
            for: skin,
            isExpanded: isExpanded,
            isWide: isWide,
            metrics: metrics,
            closedSize: closedSize,
            openSize: openSize,
            hasCompactActivity: hasCompactActivity
        ), screenWidth: screenBounds.width, closedWidth: closedSize.width)
        if skin.usesAdaptiveDashboard, !metrics.hasHardwareNotch {
            let bar = min(screenBounds.height, max(0, menuBarHeight))
            let usesMenuStrip = (isWide || attached) && bar > 0
            let inset = usesMenuStrip ? 0 : min(screenBounds.height, bar + 8)
            let bottom = max(screenBounds.minY, visibleBottom ?? screenBounds.minY)
            let isRestingInMenuStrip = usesMenuStrip && !isExpanded
            let available = isRestingInMenuStrip ? bar : max(0, screenBounds.maxY - inset - bottom)
            let height = min(size.height, available)
            return CGRect(x: screenBounds.midX - size.width / 2, y: screenBounds.maxY - inset - height,
                          width: size.width, height: height)
        }
        var frame = panelFrame(size: size, in: screenBounds)
        if skin.usesIslandSurfaceEngine, !metrics.hasHardwareNotch, !isWide, menuBarHeight > 0 {
            frame.origin.y -= menuBarHeight
        }
        return frame
    }
}
