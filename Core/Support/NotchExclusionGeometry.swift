import CoreGraphics
import Foundation

// TH-2 — the notch-safe menu bar lane.
//
// Behaviour mirrors the menu bar capacity model in thaw-app/Thaw (GPL-3.0, see NOTICE): the notch is
// known from the two auxiliary top areas, the cutout is the space between their inner edges, a fixed
// clearance is kept on each side of it, and the usable lane runs from the front app's menu titles to
// the status cluster. Re-implemented here as pure Core so it can be unit-tested without a window
// server. No timers, no AppKit: callers pass the live numbers, once.
//
// Nothing in this file moves a menu bar item. It answers where an item may sit; TH-3 decides whether
// to hide or reveal, and TH-3c (unscheduled) would do the moving.

/// A horizontal span of the menu bar, in global X (the same axis AppKit, Accessibility and Core
/// Graphics agree on — the model deliberately ignores Y).
struct MenuBarLane: Equatable, Sendable {
    var lowerX: CGFloat
    var upperX: CGFloat

    var width: CGFloat { max(0, upperX - lowerX) }
    var isEmpty: Bool { width <= 0 }

    func contains(_ x: CGFloat) -> Bool { x >= lowerX && x <= upperX }

    func fits(width itemWidth: CGFloat) -> Bool { itemWidth <= width + 0.5 }
}

/// Every live number the lane model needs, captured once per display.
struct NotchExclusionInput: Equatable, Sendable {
    /// `screen.frame` in global coordinates.
    var screenFrame: CGRect
    /// `screen.safeAreaInsets.top`; above zero on a display with a hardware notch.
    var safeAreaTop: CGFloat
    /// `screen.auxiliaryTopLeftArea?.width` / `auxiliaryTopRightArea?.width`.
    var auxiliaryLeftWidth: CGFloat?
    var auxiliaryRightWidth: CGFloat?
    /// `frame.maxY - visibleFrame.maxY`, used when the display has no notch.
    var menuBarHeight: CGFloat
    /// `applicationMenuFrame.maxX` of the front app, when it can be read.
    var applicationMenuMaxX: CGFloat?
    /// Left edge of the status cluster (Control Center, or our own rightmost item), when known.
    var statusClusterMinX: CGFloat?
    /// The silhouette the island draws right now: closed capsule while resting, open panel while open.
    var islandSize: CGSize
    var islandExpanded: Bool
    /// Points kept clear on each horizontal side of the no-go zone (Thaw's `notchGap`).
    var clearance: CGFloat

    init(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        auxiliaryLeftWidth: CGFloat? = nil,
        auxiliaryRightWidth: CGFloat? = nil,
        menuBarHeight: CGFloat,
        applicationMenuMaxX: CGFloat? = nil,
        statusClusterMinX: CGFloat? = nil,
        islandSize: CGSize = .zero,
        islandExpanded: Bool = false,
        clearance: CGFloat = NotchExclusionGeometry.defaultClearance
    ) {
        self.screenFrame = screenFrame
        self.safeAreaTop = safeAreaTop
        self.auxiliaryLeftWidth = auxiliaryLeftWidth
        self.auxiliaryRightWidth = auxiliaryRightWidth
        self.menuBarHeight = menuBarHeight
        self.applicationMenuMaxX = applicationMenuMaxX
        self.statusClusterMinX = statusClusterMinX
        self.islandSize = islandSize
        self.islandExpanded = islandExpanded
        self.clearance = clearance
    }
}

/// The resolved answer for one display: what to keep clear, and where an item may go.
struct NotchExclusionZone: Equatable, Sendable {
    /// The hardware cutout, or `nil` on a display without a notch.
    let cutout: CGRect?
    /// The island silhouette that overlaps the menu strip.
    let islandBounds: CGRect
    /// Cutout ∪ island, clipped to the screen. Empty when there is nothing to avoid.
    let noGo: CGRect
    /// Between the app menus and the no-go zone.
    let leftLane: MenuBarLane?
    /// Between the no-go zone and the status cluster. This is where our own item lives.
    let rightLane: MenuBarLane?
    /// The front app's menu titles run under the notch, so the left lane is unusable.
    let applicationMenuWrapsPastNotch: Bool

    var hasNoGoZone: Bool { noGo.width > 0 && noGo.height > 0 }

    /// The lane an item of this width should use, or `nil` when neither lane has room.
    /// The right lane is preferred: it is the side the system already lays status items out on.
    func lane(fitting itemWidth: CGFloat) -> MenuBarLane? {
        for lane in [rightLane, leftLane] {
            if let lane, lane.fits(width: itemWidth) { return lane }
        }
        return nil
    }

    /// Whether a global X sits clear of the notch and the island.
    func isClearOfNoGo(_ x: CGFloat) -> Bool {
        !hasNoGoZone || !(x > noGo.minX && x < noGo.maxX)
    }
}

enum NotchExclusionGeometry {
    /// Thaw's `notchGap`: the clearance macOS keeps on each horizontal side of a notch.
    static let defaultClearance: CGFloat = 24

    /// The smallest clearance a user may choose. Thaw assumes this same gap when it decides which
    /// items fit, so a smaller number here would put items exactly where Thaw expects none — the two
    /// apps would disagree about the same bar.
    static let minimumClearance: CGFloat = defaultClearance

    /// The largest clearance the Settings slider offers. Past this the side lanes close for good.
    static let maximumClearance: CGFloat = 48

    /// Width used when the auxiliary areas cannot be read on a notched display.
    static let fallbackCutoutWidth: CGFloat = NotchDesignSpec.fallbackClosedWidth

    /// The hardware cutout in global coordinates, or `nil` when the display has no notch.
    static func cutout(in input: NotchExclusionInput) -> CGRect? {
        guard input.safeAreaTop > 0 else { return nil }
        let frame = input.screenFrame
        let height = max(input.safeAreaTop, input.menuBarHeight)

        let width: CGFloat
        if let left = input.auxiliaryLeftWidth,
           let right = input.auxiliaryRightWidth,
           left >= 0, right >= 0,
           frame.width - left - right > 0 {
            width = frame.width - left - right
        } else {
            width = min(fallbackCutoutWidth, frame.width)
        }
        let originX = frame.midX - width / 2
        return CGRect(x: originX, y: frame.maxY - height, width: width, height: height)
    }

    /// The island silhouette, anchored to the top edge and centred, like the panel itself.
    static func islandBounds(in input: NotchExclusionInput) -> CGRect {
        let size = input.islandSize
        guard size.width > 0, size.height > 0 else { return .zero }
        let frame = input.screenFrame
        return CGRect(
            x: frame.midX - size.width / 2,
            y: frame.maxY - size.height,
            width: min(size.width, frame.width),
            height: size.height
        )
    }

    /// The silhouette the menu bar lane must keep clear, from the island's own numbers.
    ///
    /// The notch host draws a resting capsule and an open panel, and the two do not cover the same
    /// width. The lane has to be computed from what is on screen right now: a lane measured against
    /// the resting capsule while the panel is open is a lane under the panel.
    static func islandSilhouette(
        hasHardwareNotch: Bool,
        closedSize: CGSize,
        openSize: CGSize,
        isExpanded: Bool
    ) -> CGSize {
        // A display without a notch keeps the island below the bar, so nothing is reserved there.
        guard hasHardwareNotch else { return .zero }
        return isExpanded ? openSize : closedSize
    }

    /// Resolve the zone for one display.
    static func zone(_ input: NotchExclusionInput) -> NotchExclusionZone {
        let frame = input.screenFrame
        let cutoutRect = cutout(in: input)?.intersection(frame)
        let islandRect = islandBounds(in: input).intersection(frame)

        var union = CGRect.null
        if let cutoutRect, !cutoutRect.isEmpty { union = union.union(cutoutRect) }
        if !islandRect.isEmpty { union = union.union(islandRect) }
        let noGo = union.isNull ? .zero : union.intersection(frame)

        let clearance = max(0, input.clearance)
        let wraps = isWrapped(input: input, cutout: cutoutRect)

        // Left lane: from the app menu titles to the no-go zone.
        var left: MenuBarLane?
        if !wraps {
            let lower = input.applicationMenuMaxX ?? frame.minX
            let upper = (noGo.width > 0 ? noGo.minX : frame.maxX) - clearance
            if upper > lower { left = MenuBarLane(lowerX: max(lower, frame.minX), upperX: min(upper, frame.maxX)) }
        }

        // Right lane: from the no-go zone to the status cluster.
        let lower = (noGo.width > 0 ? noGo.maxX : frame.minX) + clearance
        let upper = input.statusClusterMinX ?? frame.maxX
        var right: MenuBarLane?
        if upper > lower {
            right = MenuBarLane(lowerX: max(lower, frame.minX), upperX: min(upper, frame.maxX))
        } else {
            right = nil
        }

        return NotchExclusionZone(
            cutout: cutoutRect,
            islandBounds: islandRect,
            noGo: noGo,
            leftLane: (left?.isEmpty ?? true) ? nil : left,
            rightLane: right,
            applicationMenuWrapsPastNotch: wraps
        )
    }

    /// Whether the front app's menu titles run under the notch (Thaw's collapse rule).
    static func isWrapped(input: NotchExclusionInput, cutout: CGRect?) -> Bool {
        guard let cutout, let menuMaxX = input.applicationMenuMaxX else { return false }
        return menuMaxX > cutout.maxX
    }

    /// Convenience for the notch host: metrics it already holds, plus the island size it is drawing.
    static func zone(
        forMetrics metrics: NotchMetrics,
        in screenFrame: CGRect,
        menuBarHeight: CGFloat,
        islandSize: CGSize,
        islandExpanded: Bool,
        applicationMenuMaxX: CGFloat? = nil,
        statusClusterMinX: CGFloat? = nil,
        clearance: CGFloat = defaultClearance
    ) -> NotchExclusionZone {
        // A hardware notch is the one thing the metrics own outright; the auxiliary widths are
        // recomputed from the closed size so the cutout matches the drawn capsule.
        let aux: (CGFloat?, CGFloat?) = metrics.hasHardwareNotch
            ? (max(0, (screenFrame.width - metrics.closedSize.width) / 2),
               max(0, (screenFrame.width - metrics.closedSize.width) / 2))
            : (nil, nil)
        let input = NotchExclusionInput(
            screenFrame: screenFrame,
            safeAreaTop: metrics.closedSize.height,
            auxiliaryLeftWidth: aux.0,
            auxiliaryRightWidth: aux.1,
            menuBarHeight: menuBarHeight,
            applicationMenuMaxX: applicationMenuMaxX,
            statusClusterMinX: statusClusterMinX,
            islandSize: islandSize,
            islandExpanded: islandExpanded,
            clearance: clearance
        )
        // Without a hardware notch there is no cutout, whatever the fallback widths say.
        guard metrics.hasHardwareNotch else {
            var bare = input
            bare.safeAreaTop = 0
            return zone(bare)
        }
        return zone(input)
    }
}
