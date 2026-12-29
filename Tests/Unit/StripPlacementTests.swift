import CoreGraphics
import XCTest
@testable import KatiKati

final class StripPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)

    func testBottomMappingIsTheIdentity() {
        let solved = CGRect(x: 12, y: 8, width: 243, height: 54)
        XCTAssertEqual(StripAxis.map(solved, placement: .bottom, screen: screen, topInset: 38), solved)
        XCTAssertEqual(StripAxis.mainLength(placement: .bottom, screen: screen, topInset: 38), 1710)
    }

    func testLeftRailRunsDownFromBelowTheMenuBar() {
        // Solver x = 12 from the rail's top end, 8 pt off the edge, 54 thick, 243 long.
        let solved = CGRect(x: 12, y: 8, width: 243, height: 54)
        let frame = StripAxis.map(solved, placement: .left, screen: screen, topInset: 38)
        XCTAssertEqual(frame, CGRect(x: 8, y: 1112 - 38 - 12 - 243, width: 54, height: 243))
        XCTAssertEqual(StripAxis.mainLength(placement: .left, screen: screen, topInset: 38), 1074)
    }

    func testRightRailMirrorsTheLeftOne() {
        let solved = CGRect(x: 12, y: 8, width: 243, height: 54)
        let left = StripAxis.map(solved, placement: .left, screen: screen, topInset: 38)
        let right = StripAxis.map(solved, placement: .right, screen: screen, topInset: 38)
        XCTAssertEqual(right.minY, left.minY)
        XCTAssertEqual(right.maxX, screen.maxX - 8)
        XCTAssertEqual(right.width, left.width)
    }

    func testMappedRailsStayOnAnOffsetScreen() {
        let second = CGRect(x: 1710, y: -200, width: 1440, height: 900)
        let solved = CGRect(x: 0, y: 0, width: 900 - 25, height: 46)
        for placement in [StripPlacement.left, .right] {
            let frame = StripAxis.map(solved, placement: placement, screen: second, topInset: 25)
            XCTAssertTrue(second.contains(frame), "\(placement) \(frame)")
        }
    }

    func testReservedInsetPerEdge() {
        XCTAssertEqual(StripAxis.reservedInset(frame: CGRect(x: 100, y: 8, width: 500, height: 54),
                                               placement: .bottom, screen: screen), 62)
        XCTAssertEqual(StripAxis.reservedInset(frame: CGRect(x: 8, y: 100, width: 54, height: 500),
                                               placement: .left, screen: screen), 62)
        XCTAssertEqual(StripAxis.reservedInset(frame: CGRect(x: 1648, y: 100, width: 54, height: 500),
                                               placement: .right, screen: screen), 62)
    }

    // Phase 41a retired `StripPlacement.effectiveMode` (the rail's fold of split4/split5 into
    // split3), so there is no placement→mode mapping left to pin here. The property it guaranteed is
    // now pinned against real rail frames in `RailGeometryTests.testRailsCarryEveryModeWithTheSameSlotCount`.

    func testPerDisplayOverridesFallBackToGlobal() {
        var map = StripPlacementMap()
        XCTAssertEqual(map.placement(forDisplay: "A"), .bottom)
        map = map.setting(.left, forDisplay: "A")
        XCTAssertEqual(map.placement(forDisplay: "A"), .left)
        XCTAssertEqual(map.placement(forDisplay: "B"), .bottom)
        XCTAssertEqual(map.placement(forDisplay: nil), .bottom)
        map = map.setting(.bottom, forDisplay: "A")
        XCTAssertTrue(map.perDisplay.isEmpty, "setting the global value clears the override")
        let round = StripPlacementMap.decode(map.setting(.right, forDisplay: "C").encoded())
        XCTAssertEqual(round?.placement(forDisplay: "C"), .right)
    }

    func testRailTilesAreCompact() {
        for section in BarSection.allCases where section != .apps && section != .utilities {
            let tile = section.railTileLength(barHeight: 54)
            XCTAssertGreaterThan(tile, 0)
            XCTAssertLessThanOrEqual(tile, 54 * (section == .media ? 1.7 : 1.2), "\(section) stays a compact tile on a rail")
        }
        // `.utilities` is not one tile: it is the cluster of visible utility slots (DP-1 keeps
        // Dictionary and Terminal out of it, and TR-3 adds Translate), so its length is the sum
        // of those 40 pt tiles.
        let cluster = BarSection.utilities.railTileLength(barHeight: 54)
        XCTAssertEqual(cluster, BarSection.utilitiesRailLength(visibleCount: 5),
                       "the compatibility section keeps its five-tile default")
        XCTAssertLessThanOrEqual(cluster, 54 * 4, "five 40 pt tiles fit a rail's usable run")
    }

    /// Phase 40b / Phase 49: one size for every rail tile (weather, clock, media, launcher, widgets),
    /// matching the app chips' own 40 pt width. The tile is native-sized and scaled by `dockScale`,
    /// so the bar's thickness must not change it.
    func testEveryRailTileMatchesTheAppChipsBesideIt() {
        // One utility slot is one tile; the cluster is the sum of its slots, checked below.
        for section in BarSection.allCases where section != .apps && section != .utilities {
            XCTAssertEqual(section.railTileLength(barHeight: 54), BarSection.railTileSize, "\(section)")
            XCTAssertEqual(section.railTileLength(barHeight: 30), BarSection.railTileSize,
                           "\(section): native-sized, scaled by dockScale — not by barHeight")
        }
        XCTAssertEqual(BarSection.utilitiesRailLength(visibleCount: 1), BarSection.railTileSize,
                       "one utility slot is exactly one app-chip-width tile")
        XCTAssertEqual(BarSection.utilities.railTileLength(barHeight: 54),
                       BarSection.utilitiesRailLength(visibleCount: 5),
                       "the cluster is its visible slots, not one tile")
        XCTAssertEqual(BarSection.railTileSize, ChipPillMetrics.cardWidth,
                       "a rail tile must be the width of the app chip it sits beside")
    }

    /// Phase 40c: the dot hugs the screen edge, the same rule the bottom bar already followed. Phase 18c
    /// put a rail's dot on the workspace-facing edge instead, which is why the bar and the rail disagreed.
    func testRunningDotFacesTheScreenEdge() {
        XCTAssertEqual(RunningDotEdge(placement: .bottom), .bottom)
        XCTAssertEqual(RunningDotEdge(placement: .left), .leading,
                       "on a left rail the screen edge is the leading side")
        XCTAssertEqual(RunningDotEdge(placement: .right), .trailing,
                       "on a right rail the screen edge is the trailing side")
    }

    func testUnmapInvertsMapForPointsOnARail() {
        let solved = CGRect(x: 40, y: 8, width: 300, height: 54)
        for placement in [StripPlacement.left, .right] {
            let mapped = StripAxis.map(solved, placement: placement, screen: screen, topInset: 0)
            XCTAssertEqual(StripAxis.unmap(mapped, placement: placement, screen: screen), solved, "\(placement)")
        }
        XCTAssertEqual(StripAxis.unmap(CGPoint(x: 5, y: 7), placement: .bottom, screen: screen), CGPoint(x: 5, y: 7))
    }

    func testDistanceFromStripEdgeFollowsThePlacement() {
        let p = CGPoint(x: 3, y: 500)
        XCTAssertEqual(StripAxis.distanceFromStripEdge(p, placement: .left, screen: screen), 3)
        XCTAssertEqual(StripAxis.distanceFromStripEdge(p, placement: .bottom, screen: screen), 500)
        XCTAssertEqual(StripAxis.distanceFromStripEdge(CGPoint(x: 1707, y: 500), placement: .right, screen: screen), 3)
    }

    // MARK: 18g edge-bar occupancy

    func testBottomDockLeavesEdgeBarsAlone() {
        let content: [EdgeSide: [String]] = [.left: ["widgets"], .right: ["notes"]]
        XCTAssertEqual(EdgeOccupancy.resolve(content, dock: .bottom, policy: .moveAcross), content)
    }

    func testMoveAcrossToAFreeEdge() {
        let content: [EdgeSide: [String]] = [.right: ["notes", "status"]]
        let resolved = EdgeOccupancy.resolve(content, dock: .right, policy: .moveAcross)
        XCTAssertEqual(resolved, [.left: ["notes", "status"]])
    }

    func testBothEdgesTakenMergeIntoOneBarOnTheFreeEdge() {
        let content: [EdgeSide: [String]] = [.left: ["widgets", "notes"], .right: ["notes", "status"]]
        let resolved = EdgeOccupancy.resolve(content, dock: .left, policy: .moveAcross)
        XCTAssertEqual(resolved, [.right: ["notes", "status", "widgets"]], "free side first, duplicates dropped")
    }

    func testHidePolicyDropsTheDisplacedBar() {
        let content: [EdgeSide: [String]] = [.left: ["widgets"], .right: ["notes"]]
        XCTAssertEqual(EdgeOccupancy.resolve(content, dock: .left, policy: .hide), [.right: ["notes"]])
    }

    /// DP-5: a rail scrolls vertically, so its content must pin to the top. `.leading` has no
    /// vertical meaning, which left a long rail centred and clipped at both ends.
    func testRailPinsItsScrollContentToTheTop() {
        XCTAssertTrue(StripScrollAnchor.pinsToTop(isRail: true))
        XCTAssertFalse(StripScrollAnchor.pinsToTop(isRail: false))
    }

    /// The widget block rides the bar's trailing end, where the capsule stands. An overflowing bar
    /// must start pinned there, or the last tile slides under the Control Centre disc.
    func testBarPinsItsScrollContentToTheTrailingEnd() {
        XCTAssertTrue(StripScrollAnchor.pinsToTrailing(isRail: false))
        XCTAssertFalse(StripScrollAnchor.pinsToTrailing(isRail: true))
    }
    func testSplitDockReservesCapsuleSpaceWithoutClippingTrailingUtilityTiles() throws {
        let islands = DockModularityValidator.renderIslands(for: .default, mode: .split3, legacyOrder: [])
        let slot = try XCTUnwrap(islands.indices.last)
        let frame = PanelGeometry.islandTargetFrame(
            slot: slot, contentWidth: 0, mode: .split3,
            on: PanelScreenGeometry(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)),
            capsuleOwnerSlot: slot, dockIslands: islands
        )
        let metrics = PanelLayoutMetrics.tungstenEdge
        // Both ends carry the same content inset: the capsule stands outside the plate, so the
        // plate keeps no extra trailing clearance that would read as a dead strip of plate.
        let expected = 7 * BarSection.railTileSize + 6 * DockSpacingConfig.default.iconSpacing
            + 2 * IslandChrome.contentInset
        XCTAssertEqual(frame.width - 2 * metrics.shadowPadding, expected, accuracy: 0.01)
    }

}
