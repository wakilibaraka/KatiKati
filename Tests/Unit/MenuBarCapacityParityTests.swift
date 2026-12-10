import XCTest

// TH-2 parity — Thaw's own menu bar capacity numbers, replayed against our lane model.
//
// Thaw (`MenuBarCapacitySnapshot`, GPL-3.0, see NOTICE) is the app that actually moves items, so its
// numbers are the ones that matter in the field. Our model is tested on numbers we chose; this file
// pins the few constants and rules the two implementations share, so a change on either side that
// disagrees shows up as a red test instead of an item nudged into the cutout.

final class MenuBarCapacityParityTests: XCTestCase {
    /// 14" MacBook panel, from the TH-2 test file.
    private let macbook = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func macbookInput(
        menusMaxX: CGFloat? = 320,
        clusterMinX: CGFloat? = nil,
        island: CGSize = CGSize(width: 185, height: 32)
    ) -> NotchExclusionInput {
        NotchExclusionInput(
            screenFrame: macbook,
            safeAreaTop: 32,
            auxiliaryLeftWidth: 664,
            auxiliaryRightWidth: 664,
            menuBarHeight: 32,
            applicationMenuMaxX: menusMaxX,
            statusClusterMinX: clusterMinX,
            islandSize: island,
            islandExpanded: false,
            clearance: NotchExclusionGeometry.defaultClearance
        )
    }

    /// Thaw: `MenuBarCapacitySnapshot.notchGap = 24` — "the clearance macOS keeps on each horizontal
    /// side of a notch".
    func testNotchGapIsThawsTwentyFourPointsOnBothSides() {
        XCTAssertEqual(NotchExclusionGeometry.defaultClearance, 24)
        let zone = NotchExclusionGeometry.zone(macbookInput())
        XCTAssertEqual(zone.rightLane?.lowerX, zone.noGo.maxX + 24)
        XCTAssertEqual(zone.leftLane?.upperX, zone.noGo.minX - 24)
    }

    /// Thaw: the usable lane starts at `max(notchFrame.maxX + notchGap, menuBoundary)`.
    func testAnItemStartsAfterTheGapAndNotOnTheCutoutEdge() {
        let zone = NotchExclusionGeometry.zone(macbookInput())
        let itemWidth: CGFloat = 28
        let lane = zone.lane(fitting: itemWidth)
        let laneStart = try? XCTUnwrap(lane).lowerX
        XCTAssertEqual(laneStart, zone.noGo.maxX + 24)
        XCTAssertTrue(zone.isClearOfNoGo(lane!.lowerX + itemWidth / 2),
                      "an item at the start of the lane is clear of the cutout")
        XCTAssertFalse(zone.rightLane!.contains(zone.noGo.maxX + 2),
                       "2 pt after the cutout is inside the gap Thaw keeps, so it is not lane")
    }

    /// Thaw: `applicationMenuWrapsPastNotch = applicationMenuFrame.maxX > notchFrame.maxX` — when the
    /// front app's titles run under the notch, the lane collapses and no drag can grab an item there.
    func testWrappedApplicationMenusCollapseTheLaneLikeThaw() {
        let cutoutMaxX: CGFloat = 848
        let zone = NotchExclusionGeometry.zone(macbookInput(menusMaxX: cutoutMaxX + 1))
        XCTAssertTrue(zone.applicationMenuWrapsPastNotch)
        XCTAssertNil(zone.leftLane)
    }

    /// Thaw keeps the usable area inside the display bounds; ours must clamp the same way when a
    /// display is smaller than the sum of its parts.
    func testLanesStayInsideTheDisplayBounds() {
        var input = macbookInput(menusMaxX: -400, clusterMinX: 4000)
        input.screenFrame = CGRect(x: 1512, y: 0, width: 720, height: 450)
        input.auxiliaryLeftWidth = 260
        input.auxiliaryRightWidth = 260
        input.safeAreaTop = 24
        input.menuBarHeight = 24
        let zone = NotchExclusionGeometry.zone(input)
        XCTAssertGreaterThanOrEqual(zone.rightLane?.lowerX ?? .infinity, 1512)
        XCTAssertLessThanOrEqual(zone.rightLane?.upperX ?? -.infinity, 1512 + 720)
        XCTAssertLessThanOrEqual(zone.leftLane?.upperX ?? -.infinity, 1512 + 720)
    }
}
