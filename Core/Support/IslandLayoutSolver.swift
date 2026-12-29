import CoreGraphics
import Foundation

/// Pure geometry solver for multi-island and single-island taskbar layouts.
///
/// Ports the SplitBar-old `layoutIslands` algorithm and overflow-collapse loop into
/// a pure, deterministic engine while enforcing KatiKati's tungsten clamp discipline:
/// - All island frames remain strictly within `visibleFrame` / screen bounds.
/// - Minimum inter-island gap of 0.5 pt is enforced under all conditions.
/// - All frames use bottom-left origin screen space matching macOS / AppKit window frames.
/// - In all 4 modes (`windows`, `split3`, `split4`, `centered`), sections are mapped
///   without loss and `showsOverflow` triggers only when space is exhausted.
enum IslandLayoutSolver {
    /// The computed layout containing island frames and app chip overflow state.
    struct IslandLayout: Equatable, Sendable {
        /// A discrete floating bar segment / panel slot.
        struct Island: Equatable, Sendable {
            /// 0-based slot index of the island for the active layout mode.
            var slot: Int
            /// Logical content sections assigned to this island.
            var sections: [BarSection]
            /// Absolute window frame in bottom-left screen space.
            var frame: CGRect
            /// Intrinsic main-axis length the island's sections need at this bar height, measured
            /// **before** any shrink (slice DP-4). A split island squeezed by the span keeps its
            /// content at this width and scrolls it; the frame no longer implies the content.
            var contentWidth: CGFloat

            init(slot: Int, sections: [BarSection], frame: CGRect, contentWidth: CGFloat? = nil) {
                self.slot = slot
                self.sections = sections
                self.frame = frame
                self.contentWidth = contentWidth ?? frame.width
            }

            /// The frame is narrower than what the sections draw, so the strip scrolls (it already
            /// lives in a `ScrollView` with the edge fade) instead of pretending the island fits.
            var isClipping: Bool { contentWidth > frame.width + 0.5 }
        }

        /// The islands produced for the layout mode.
        var islands: [Island]
        /// Number of app tiles visible before overflow takes effect.
        var visibleAppTiles: Int
        /// Whether app tiles exceeded available space and collapsed into overflow.
        var showsOverflow: Bool
    }

    /// Tile stride derived from bar height.
    static func tileStride(barHeight: CGFloat) -> CGFloat {
        max(28, barHeight - 4) + 4
    }

    /// Intrinsic width for apps given a tile count, stride, and cluster width.
    static func appsContentWidth(count: Int, tileStride: CGFloat, clusterWidth: CGFloat) -> CGFloat {
        CGFloat(count) * tileStride + clusterWidth + 24
    }

    /// Computes island geometry for a given screen width and configuration.
    ///
    /// - Parameters:
    ///   - screenWidth: Screen width in points.
    ///   - mode: Active layout mode (`.windows`, `.split3`, `.split4`, `.centered`).
    ///   - tileStride: Horizontal stride per app chip.
    ///   - appCount: Total number of app items to lay out.
    ///   - weatherWidth: Fixed width of the weather widget/island.
    ///   - clockWidth: Fixed width of the clock / calendar widget.
    ///   - clusterWidth: Utility cluster width (drawer, shelf, trash, pinned folders).
    ///   - gap: Inter-island gap in points (enforces minimum 0.5 pt).
    ///   - margin: Outer horizontal margin from screen edges.
    ///   - barHeight: Height of the taskbar panels.
    ///   - bottomMargin: Distance from the bottom of the screen.
    ///   - centeredWidth: Target width for `.centered` mode (default: 720).
    ///   - screenOriginX: Left origin X of the screen (default: 0).
    ///   - screenMinY: Bottom origin Y of the screen (default: 0).
    ///   - appsTrailingClearance: Room to keep free at the apps island's trailing end for the
    ///     caller's drawer capsule (default: 0, i.e. no reservation).
    /// - Returns: Complete `IslandLayout` with valid frames and overflow flags.
    static func layout(
        screenWidth: CGFloat,
        mode: BarLayoutMode,
        widgetOrder: [BarSection] = BarSection.defaultOrder,
        widgetWidths: [BarSection: CGFloat] = [:],
        tileStride: CGFloat,
        appCount: Int,
        weatherWidth: CGFloat = 120,
        clockWidth: CGFloat = 160,
        clusterWidth: CGFloat,
        gap: CGFloat,
        margin: CGFloat,
        barHeight: CGFloat,
        bottomMargin: CGFloat,
        centeredWidth: CGFloat = 720,
        screenOriginX: CGFloat = 0,
        screenMinY: CGFloat = 0,
        appsTrailingClearance: CGFloat = 0,
        contentInset: CGFloat = IslandChrome.contentInset,
        enforceMinimumWidgetWidths: Bool = true,
        dockIslands: [[DockRenderBlock]]? = nil,
        dockIconSpacing: CGFloat = DockSpacingConfig.default.iconSpacing,
        fixedCapsuleOwnerSlot: Int? = nil
    ) -> IslandLayout {
        let effectiveGap = max(0.5, gap)
        let effectiveMargin = max(0, margin)
        let y = screenMinY + bottomMargin
        let islandSections = dockIslands?.map { $0.flatMap(\.geometrySections) }
            ?? BarSection.islands(for: mode, order: widgetOrder)
        let chromeScale = IslandChrome.scale(barHeight: barHeight)

        func width(for section: BarSection) -> CGFloat {
            // Floor stored overrides at the section's intrinsic minimum on horizontal bars — legacy
            // values (e.g. clock = 40) starve horizontal pills. Vertical rails pass explicit compact
            // square/tile lengths (`enforceMinimumWidgetWidths = false`) so split islands hug tiles.
            if let custom = widgetWidths[section] {
                return enforceMinimumWidgetWidths ? max(custom, section.minimumWidgetWidth) : max(1, custom)
            }
            switch section {
            case .weather: return weatherWidth
            case .clock: return clockWidth
            case .media, .utilities, .launcher, .widgets, .calendar, .system, .devices, .drives, .dictionary, .terminal, .ai: return section.defaultWidgetWidth

            case .apps: return 0
            }
        }

        // Widget widths are authored at the native bar height and scale with it, like the chips
        // drawn inside them — a 120 pt bar no longer clips a 54 pt-sized pill (Phase 11d).
        func sectionsWidth(_ sections: [BarSection]) -> (total: CGFloat, count: Int) {
            let widths = sections.filter { $0 != .apps }.map(width(for:)).filter { $0 > 0 }
            return (widths.reduce(0, +) * chromeScale, widths.count)
        }

        // Single-island modes: the older 8 pt inner-gap estimate (Phase 11b reworks these).
        func fixedWidth(_ sections: [BarSection]) -> CGFloat? {
            if sections.contains(.apps) { return nil }
            let (total, count) = sectionsWidth(sections)
            return count > 0 ? total + CGFloat(count - 1) * 8 : total
        }

        // Split modes: the width the strip really draws — content insets + dividers (Phase 11a).
        func fixedIslandWidth(_ sections: [BarSection]) -> CGFloat {
            let (total, count) = sectionsWidth(sections)
            return IslandChrome.fixedIslandWidth(contentWidth: total, sectionCount: count,
                                                 scale: chromeScale, inset: contentInset)
        }

        func modularIslandWidth(_ blocks: [DockRenderBlock]) -> CGFloat {
            let spacing = enforceMinimumWidgetWidths ? dockIconSpacing : IslandChrome.railChipSpacing
            let content = blocks.reduce(CGFloat.zero) { total, block in
                switch block {
                case .section(let section): return total + width(for: section)
                case .shelf, .drawer, .backgroundApps: return total + BarSection.railTileSize
                case .utilities(let kinds):
                    return total + CGFloat(kinds.count) * BarSection.railTileSize
                        + CGFloat(max(0, kinds.count - 1)) * spacing
                }
            }
            // No extra trailing clearance: the capsule stands outside the plate, and the strip pads
            // both ends with `contentInset` only, so the plate hugs its content on both sides.
            return (content + 2 * contentInset
                + CGFloat(max(0, blocks.count - 1)) * spacing) * chromeScale
        }

        func appsWidth(_ count: Int) -> CGFloat {
            appsContentWidth(count: count, tileStride: tileStride, clusterWidth: clusterWidth)
        }

        switch mode {
        case .windows:
            // Single continuous full-width strip across the screen.
            let availableWidth = max(0, screenWidth - 2 * effectiveMargin)
            let allFixedSections = islandSections[0].filter { $0 != .apps }
            let fixedElements = fixedWidth(allFixedSections) ?? 0
            
            // Treat the dividers between fixed sections and apps
            let numberOfGaps = max(0, islandSections[0].count - 1)
            let totalInnerGap = CGFloat(numberOfGaps) * 8
            
            let availableForApps = max(0, availableWidth - (fixedElements + totalInnerGap))

            var visibleApps = appCount
            while visibleApps > 1, appsWidth(visibleApps) > availableForApps {
                visibleApps -= 1
            }
            let overflow = visibleApps < appCount

            let frame = CGRect(
                x: screenOriginX + effectiveMargin,
                y: y,
                width: availableWidth,
                height: barHeight
            )
            let island = IslandLayout.Island(slot: 0, sections: islandSections[0], frame: frame,
                                             contentWidth: fixedElements + totalInnerGap + appsWidth(visibleApps))
            return IslandLayout(islands: [island], visibleAppTiles: visibleApps, showsOverflow: overflow)

        case .centered:
            // Single floating centered island hugging its content.
            let maxAllowedWidth = max(0, screenWidth - 2 * effectiveMargin)
            let allFixedSections = islandSections[0].filter { $0 != .apps }
            let fixedElements = fixedWidth(allFixedSections) ?? 0
            
            let numberOfGaps = max(0, islandSections[0].count - 1)
            let totalInnerGap = CGFloat(numberOfGaps) * 8
            
            let totalFixedSpace = fixedElements + totalInnerGap

            var visibleApps = appCount
            while visibleApps > 1, (appsWidth(visibleApps) + totalFixedSpace) > maxAllowedWidth {
                visibleApps -= 1
            }
            let overflow = visibleApps < appCount

            let intrinsic = appsWidth(visibleApps) + totalFixedSpace
            let finalWidth = min(maxAllowedWidth, max(min(centeredWidth, maxAllowedWidth), intrinsic))
            let x = screenOriginX + (screenWidth - finalWidth) / 2

            let frame = CGRect(x: x, y: y, width: finalWidth, height: barHeight)
            let island = IslandLayout.Island(slot: 0, sections: islandSections[0], frame: frame,
                                             contentWidth: intrinsic)
            return IslandLayout(islands: [island], visibleAppTiles: visibleApps, showsOverflow: overflow)

        case .split3, .split4, .split5:
            var frames = [CGRect](repeating: .zero, count: islandSections.count)
            let appsIndex = islandSections.firstIndex(where: { $0.contains(.apps) }) ?? 0
            let hasApps = islandSections.indices.contains(appsIndex) && islandSections[appsIndex].contains(.apps)

            // Overlap resolution (Phase 11a): the fixed islands plus the smallest apps island
            // must fit the span. First collapse the gaps to their minimum, then shrink the fixed
            // islands proportionally (their content scrolls inside). Islands never overlap.
            // DP-4: the width each island needs, kept beside the width it gets. Shrinking is a
            // subtraction from the frame, never a claim that the chips got narrower.
            let intrinsicWidths = islandSections.enumerated().map { index, sections in
                if sections.contains(.apps) { return CGFloat.zero }
                let width = dockIslands.map { modularIslandWidth($0[index]) } ?? fixedIslandWidth(sections)
                return width + (index == fixedCapsuleOwnerSlot ? appsTrailingClearance : 0)
            }
            var fixedWidths = intrinsicWidths
            let span = max(0, screenWidth - 2 * effectiveMargin)
            let gapCount = CGFloat(max(0, islandSections.count - 1))
            let minApps = hasApps ? min(appsWidth(1), span) : 0
            var islandGap = effectiveGap
            func required() -> CGFloat { fixedWidths.reduce(0, +) + gapCount * islandGap + minApps }
            if required() > span { islandGap = 0.5 }
            let fixedTotal = fixedWidths.reduce(0, +)
            if required() > span, fixedTotal > 0 {
                let shrink = max(0, (span - minApps - gapCount * islandGap) / fixedTotal)
                fixedWidths = fixedWidths.map { $0 * shrink }
            }

            // Position leading islands from left to right.
            var leftEdge = screenOriginX + effectiveMargin
            for index in 0..<appsIndex {
                let width = fixedWidths[index]
                frames[index] = CGRect(x: leftEdge, y: y, width: width, height: barHeight)
                leftEdge += width + islandGap
            }

            // Position trailing islands from right to left.
            var rightEdge = screenOriginX + screenWidth - effectiveMargin
            for index in stride(from: islandSections.count - 1, through: appsIndex + 1, by: -1) {
                let width = fixedWidths[index]
                rightEdge -= width
                frames[index] = CGRect(x: rightEdge, y: y, width: width, height: barHeight)
                rightEdge -= islandGap
            }

            var visibleApps = appCount
            var overflow = false

            if hasApps {
                // The apps island stays screen-centred while it fits; with lopsided widget groups
                // it slides toward the roomier side instead of dropping tiles early.
                let available = max(0, rightEdge - leftEdge)
                while visibleApps > 1, appsWidth(visibleApps) > available {
                    visibleApps -= 1
                }
                overflow = visibleApps < appCount

                let width = min(appsWidth(visibleApps), available)
                let centredX = screenOriginX + (screenWidth - width) / 2
                // Keep `appsTrailingClearance` free at the apps island's trailing end: the caller's
                // drawer capsule rides there (beside the island on the bottom bar, below it on a rail),
                // and `width` already excludes that slot. An island with no room to centre in — a rail's
                // filled apps island (Phase 41b) — sits flush with the leading group instead, so the
                // capsule always lands between the apps island and the trailing group, never on it.
                let clearanceX = max(leftEdge, rightEdge - width - max(0, appsTrailingClearance))
                let x = min(max(centredX, leftEdge), clearanceX)
                frames[appsIndex] = CGRect(x: x, y: y, width: width, height: barHeight)
            }

            let islands = islandSections.enumerated().map { (index, sections) in
                IslandLayout.Island(
                    slot: index,
                    sections: sections,
                    frame: frames[index],
                    contentWidth: sections.contains(.apps) ? appsWidth(visibleApps) : intrinsicWidths[index]
                )
            }
            return IslandLayout(islands: islands, visibleAppTiles: visibleApps, showsOverflow: overflow)
        }
    }

    /// Validates an IslandLayout against tungsten clamp discipline rules.
    ///
    /// Ensures:
    /// - Every island frame is inside the screen bounds.
    /// - Every island has non-negative width and matching height.
    /// - Multiple islands have at least `minGap` space between them.
    static func validate(
        layout: IslandLayout,
        screenWidth: CGFloat,
        screenOriginX: CGFloat = 0,
        expectedBarHeight: CGFloat? = nil,
        minGap: CGFloat = 0.5
    ) -> Bool {
        guard !layout.islands.isEmpty else { return false }

        let minScreenX = screenOriginX
        let maxScreenX = screenOriginX + screenWidth

        for island in layout.islands {
            if island.frame.minX < minScreenX - 0.001 { return false }
            if island.frame.maxX > maxScreenX + 0.001 { return false }
            if island.frame.width <= 0 { return false }
            if let expectedBarHeight, abs(island.frame.height - expectedBarHeight) > 0.001 {
                return false
            }
        }

        if layout.islands.count > 1 {
            let sorted = layout.islands.sorted { $0.frame.minX < $1.frame.minX }
            for i in 0..<(sorted.count - 1) {
                let current = sorted[i]
                let next = sorted[i + 1]
                let actualGap = next.frame.minX - current.frame.maxX
                if actualGap < minGap - 0.001 {
                    return false
                }
            }
        }

        return true
    }
}

/// Which island hosts the Background Apps block on a bar (slice DP-4).
///
/// `backgroundApps` is a slot without a `BarSection`, so it is invisible to `derivedSections` and
/// used to be placed off the **apps** island's frame. In a split bar that put the block in the gap
/// between the apps island and the trailing group — the block floated where neither group owned it.
/// The rule is the trailing island when the bar has one, and the apps island when it does not
/// (single-island modes, or every trailing section hidden). Rails use the same shapes, so a rail
/// anchor is the bottom-most island.
enum BackgroundAppsAnchor {
    /// Slot index of the island that owns the block, or `nil` when there is no island to own it.
    /// A rail stacks its islands top-to-bottom and the block hangs off the apps island, so a rail
    /// keeps the apps island as host; the trailing-island rule is a horizontal-bar rule.
    static func hostSlot(islands: [[BarSection]], isRail: Bool = false) -> Int? {
        guard !islands.isEmpty else { return nil }
        let apps = islands.firstIndex { $0.contains(.apps) }
        guard !isRail else { return apps }
        let trailing = islands.count - 1
        guard trailing != apps, !islands[trailing].isEmpty else { return apps }
        return trailing
    }
}

/// Thickness and chip pitch of a side rail (slice DP-5).
///
/// The rail used to be one `metrics.panelHeight` thick (54 pt at the native size) while a tile inside
/// was 40 pt, so 14 pt of cross-axis slack went to nothing, and the along-rail pitch was the fixed
/// `railChipStride` regardless of how many chips the rail had. The native vertical Dock is ~42–46 pt
/// wide with a tight pitch. Two formulas replace both numbers:
///
/// - thickness `T = tile + 2·inset` (`inset` 3–4), scaled with the bar and clamped to `maximumThickness`;
/// - pitch `min(tile + gap, (usable − 2·inset) / (count + 0.5))`, floored at `minimumPitch`. When the
///   floor does not fit the count, `overflows` is true and the strip scrolls its app tiles instead of
///   clipping the last one.
///
/// Pure and total so the solver, the strip and the tests share one arithmetic.
enum RailPitchPlan {
    /// Cross-axis padding inside a rail's plate, each side. 4 keeps a 40 pt tile off the plate's edge
    /// while landing the plate at 48 pt — inside the native 42–46 pt range once the bar is smaller.
    static let inset: CGFloat = 4
    /// A rail plate never grows past this on the cross axis, however tall the bar gets.
    static let maximumThickness: CGFloat = 48
    /// Smallest pitch that still leaves two neighbouring tiles distinguishable.
    static let minimumPitch: CGFloat = 26

    struct Plan: Equatable, Sendable {
        /// Distance from one chip's leading edge to the next, along the rail.
        let pitch: CGFloat
        /// Cross-axis thickness of the rail's plate.
        let thickness: CGFloat
        /// The legibility floor does not fit `count` chips: the strip scrolls rather than clips.
        let overflows: Bool
    }

    static func thickness(barHeight: CGFloat, tile: CGFloat = BarSection.railTileSize) -> CGFloat {
        min((tile + 2 * inset) * IslandChrome.scale(barHeight: barHeight), maximumThickness)
    }

    /// - Parameters:
    ///   - usable: length the rail has for chips, ends included.
    ///   - count: chips the rail wants to show.
    ///   - barHeight: the bar's height, the rail's scale reference.
    static func resolve(usable: CGFloat, count: Int, barHeight: CGFloat) -> Plan {
        let scale = IslandChrome.scale(barHeight: barHeight)
        let natural = (BarSection.railTileSize + IslandChrome.railChipSpacing) * scale
        let floor = minimumPitch * scale
        let thickness = thickness(barHeight: barHeight)
        guard count > 0 else { return Plan(pitch: natural, thickness: thickness, overflows: false) }
        let budget = max(0, usable - 2 * inset * scale)
        let fit = budget / (CGFloat(count) + 0.5)
        return Plan(pitch: max(floor, min(natural, fit)), thickness: thickness, overflows: fit < floor)
    }

    /// Length a widget tile keeps when the pitch shrinks: the tile plus its gap, minus that gap.
    /// Authored at native scale, like every widget width the solver takes.
    static func widgetTile(pitch: CGFloat, barHeight: CGFloat) -> CGFloat {
        max(0, pitch / max(IslandChrome.scale(barHeight: barHeight), 0.01) - IslandChrome.railChipSpacing)
    }
}

/// How Wide (`.windows`) spends the width its plate has but its content does not (slice DP-3).
///
/// Wide forces the strip to the plate's width, and until DP-3 two dividers absorbed every spare
/// point with a bare `Spacer(minLength: 9)` — one widget pinned hard left, the tail pinned hard
/// right, and two dead voids wherever the windows row was short. The rule here is one small, equal
/// step instead: each boundary grows by at most `gapCap`, and whatever is left over is split evenly
/// between the two ends, so the bar reads as balanced rather than as two holes.
///
/// Pure and total so the strip's custom layout and the tests share one arithmetic:
/// `gap · interiorGaps + 2 · endPadding == spare` exactly, for every input.
enum WideGapPlan {
    /// The most one boundary may grow by. The bar's own chip spacing is 2 pt and its divider gap 9 pt,
    /// so 24 keeps Wide visibly airier than Compact without turning a short row into a scatter.
    static let gapCap: CGFloat = 24

    struct Plan: Equatable, Sendable {
        /// Extra points added to every **interior** gap, on top of `baseSpacing`.
        let gap: CGFloat
        /// Points added at each end, equal on both sides.
        let endPadding: CGFloat
    }

    /// - Parameters:
    ///   - spare: width left after the content and the bar's own spacing.
    ///   - interiorGaps: number of gaps between the n subviews (`n - 1`).
    ///   - cap: most any one gap may grow by.
    static func resolve(spare: CGFloat, interiorGaps: Int, cap: CGFloat = gapCap) -> Plan {
        let gaps = max(0, interiorGaps)
        let budget = max(0, spare)
        guard budget > 0, gaps > 0 else { return Plan(gap: 0, endPadding: budget / 2) }
        // Share the spare across the interior gaps **and** the two ends, so a capped gap leaves a
        // symmetric margin instead of a single void.
        let share = budget / CGFloat(gaps + 2)
        let gap = min(cap, share)
        let remainder = max(0, budget - gap * CGFloat(gaps))
        return Plan(gap: gap, endPadding: remainder / 2)
    }
}

/// Wide-bar spare-width distribution that keeps icons and tool tiles strictly at `Icon Spacing`
/// while absorbing leftover bar width at major zone boundaries (between left widgets, apps, and
/// right widgets), or equally at both ends when no flex boundary exists.
/// Conservation invariant: `boundaryExtra * CGFloat(flexBoundaryCount) + 2 * endPadding == max(0, spare)`.
enum WideZoneSpacerPlan {
    struct Plan: Equatable, Sendable {
        /// Total extra width added around each flex boundary (`boundaryExtra / 2` before and after).
        let boundaryExtra: CGFloat
        /// Points added at each end when there are no flex boundaries.
        let endPadding: CGFloat
    }

    static func resolve(spare: CGFloat, flexBoundaryCount: Int) -> Plan {
        let budget = max(0, spare)
        let count = max(0, flexBoundaryCount)
        guard budget > 0 else { return Plan(boundaryExtra: 0, endPadding: 0) }
        guard count > 0 else { return Plan(boundaryExtra: 0, endPadding: budget / 2) }
        return Plan(boundaryExtra: budget / CGFloat(count), endPadding: 0)
    }
}

/// Chrome `DockStripView` draws around and between a fixed island's sections: the horizontal
/// content inset at both ends and a divider gap between neighbouring sections, both scaled with
/// the bar height. The solver sizes fixed islands with it so a frame never clips its own content
/// (Phase 11a: split islands were 8 pt-gap estimates, ~45 pt narrower than what the strip drew).
enum IslandChrome {
    /// `DockStripView.Style.chipContentInset` at native scale. **8, not 16** since Phase 49
    /// (owner: "Unify chrome, tighten ends & fix media width"): widgets and icons sit 7 pt inside
    /// the 54 pt bar on the cross axis (`(54 - 40) / 2 = 7`), so an 8 pt main-axis inset puts the
    /// tile's own 14 pt continuous corner well clear of the island's 16 pt corner arc while
    /// eliminating the 8 pt of dead end space on each side. `testContentInsetClearsThePlateCorner`
    /// pins that geometric clearance.
    static let contentInset: CGFloat = 8
    /// End padding of a **rail** island along the rail's axis (Phase 49, owner: "Hug content with
    /// balanced insets"): 8 pt matches the horizontal bar and gives the 40×40 rail tiles breathing
    /// room from the top and bottom island curves (Phase 42's 4 pt pushed the top/bottom tiles into
    /// the rounded corners).
    static let railContentInset: CGFloat = 8
    /// Divider gap between sections inside one island (`StripContextMenuZone.dividerGapWidth`).
    static let dividerGap: CGFloat = StripContextMenuZone.dividerGapWidth
    /// The bar height `dockScale` is measured against (`DockPanelHeight.native`).
    static let nativeBarHeight: CGFloat = 54

    /// Gap between two chips stacked on a side rail, at native scale. Rail-only: the bottom bar's
    /// `ChipPillMetrics.chipSpacing` is shared with the `StripContextMenuZone` thresholds and stays
    /// put. `DockStripView.Style.railChipSpacing` reads this, so the strip and the solver cannot
    /// disagree about how long the apps island's content really is.
    ///
    /// **2, not 4, since Phase 42** (owner 2026-10-15: "use the mac dock spacing"): 2 is what the
    /// native Dock itself leaves between two icons — its tile box is `tilesize + 2` (36 → 38 on the
    /// owner's side dock, measured from the Dock's accessibility tree) — and it is the number the
    /// bottom bar already uses, so both axes now pack at one pitch.
    static let railChipSpacing: CGFloat = 2

    /// Native per-chip stride along a **rail's** main axis: the 40 pt rail tile plus the rail's own
    /// chip gap. The solver caps a rail's app tiles with this instead of the bottom bar's
    /// `tileStride(barHeight:)`, which is 54 at the native height and would drop a chip the rail can
    /// actually show (Phase 41b).
    static func railChipStride(barHeight: CGFloat) -> CGFloat {
        (BarSection.railTileSize + railChipSpacing) * scale(barHeight: barHeight)
    }

    static func scale(barHeight: CGFloat) -> CGFloat {
        barHeight / nativeBarHeight
    }

    /// - Parameter inset: end padding, `contentInset` on the bottom bar and `railContentInset` on a
    ///   rail (`PanelGeometry` passes the rail's). A rail island sized with the bar's 16 pt would draw
    ///   the dead ends Phase 42 removed, no matter what the strip pads.
    static func fixedIslandWidth(contentWidth: CGFloat, sectionCount: Int, scale: CGFloat,
                                 inset: CGFloat = contentInset) -> CGFloat {
        guard sectionCount > 0 else { return 0 }
        return contentWidth + 2 * inset * scale + CGFloat(sectionCount - 1) * dividerGap * scale
    }

    /// Chrome + island gaps a mode spends besides the widget widths themselves; feeds the widget
    /// auto-degrade budget so L→M→S kicks in before islands would collide.
    ///
    /// Deliberately on the shared `contentInset`: on a rail the real frames are *smaller* than this
    /// budget assumes (Phase 42's 4 pt ends), so the degrade stays conservative — it can drop a widget
    /// preset early, never clip one.
    static func overhead(mode: BarLayoutMode, order: [BarSection], gap: CGFloat, scale: CGFloat) -> CGFloat {
        let islands = BarSection.islands(for: mode, order: order)
        var total = CGFloat(max(0, islands.count - 1)) * max(0.5, gap)
        for sections in islands {
            let widgets = sections.filter { $0 != .apps }.count
            if sections.contains(.apps) {
                total += CGFloat(widgets) * dividerGap * scale
            } else if widgets > 0 {
                total += fixedIslandWidth(contentWidth: 0, sectionCount: widgets, scale: scale)
            }
        }
        return total
    }
}

