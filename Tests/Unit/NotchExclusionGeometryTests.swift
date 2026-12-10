import XCTest

// TH-2 — the pure lane model behind "no menu bar item under the notch or under the island".
// Compiled straight into the test target (like `SettingsTabTests`), so no `import KatiKati`.

final class NotchExclusionGeometryTests: XCTestCase {
    /// A 14" MacBook panel: 1512 × 982, 664 pt either side of the cutout, 32 pt top safe area.
    private let macbook = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func macbookInput(
        island: CGSize = CGSize(width: 185, height: 32),
        expanded: Bool = false,
        menusMaxX: CGFloat? = 320,
        clusterMinX: CGFloat? = nil,
        clearance: CGFloat = NotchExclusionGeometry.defaultClearance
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
            islandExpanded: expanded,
            clearance: clearance
        )
    }

    // MARK: - Cutout

    func testCutoutSitsBetweenTheAuxiliaryAreas() {
        let zone = NotchExclusionGeometry.zone(macbookInput())
        let cutout = try? XCTUnwrap(zone.cutout)
        XCTAssertEqual(cutout?.minX, 664)
        XCTAssertEqual(cutout?.width, 1512 - 664 - 664)
        XCTAssertEqual(cutout?.maxY, macbook.maxY)
        XCTAssertEqual(cutout?.height, 32)
    }

    func testNotchlessDisplayHasNoCutoutAndOneWideLane() {
        let input = NotchExclusionInput(
            screenFrame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            safeAreaTop: 0,
            menuBarHeight: 24,
            applicationMenuMaxX: 400,
            statusClusterMinX: 2200,
            islandSize: CGSize(width: 148, height: 28)
        )
        let zone = NotchExclusionGeometry.zone(input)
        XCTAssertNil(zone.cutout, "no hardware notch, so nothing is cut out of the display")
        XCTAssertFalse(zone.applicationMenuWrapsPastNotch)
        XCTAssertEqual(zone.leftLane?.lowerX, 400)
        XCTAssertEqual(zone.rightLane?.upperX, 2200)
    }

    // MARK: - Clearance

    func testLanesKeepTheClearanceOnBothSidesOfTheNoGoZone() {
        let zone = NotchExclusionGeometry.zone(macbookInput())
        let noGo = zone.noGo
        XCTAssertEqual(zone.rightLane?.lowerX, noGo.maxX + 24)
        XCTAssertEqual(zone.leftLane?.upperX, noGo.minX - 24)
    }

    func testClearanceOfZeroPutsTheLaneEdgeOnTheNoGoZone() {
        let zone = NotchExclusionGeometry.zone(macbookInput(clearance: 0))
        XCTAssertEqual(zone.rightLane?.lowerX, zone.noGo.maxX)
    }

    // MARK: - Island wider than the cutout

    func testWideIslandEatsIntoLanesInsteadOfLettingItemsHideBehindIt() {
        let narrow = NotchExclusionGeometry.zone(macbookInput(island: CGSize(width: 185, height: 32)))
        let wide = NotchExclusionGeometry.zone(macbookInput(island: CGSize(width: 660, height: 236)))
        XCTAssertGreaterThan(wide.noGo.width, narrow.noGo.width)
        XCTAssertGreaterThan(wide.rightLane!.lowerX, narrow.rightLane!.lowerX)
        XCTAssertLessThan(wide.leftLane!.upperX, narrow.leftLane!.upperX)
    }

    func testOpenIslandIsAnchoredToTheTopEdgeAndStaysOnScreen() {
        let zone = NotchExclusionGeometry.zone(macbookInput(island: CGSize(width: 660, height: 236), expanded: true))
        XCTAssertEqual(zone.islandBounds.maxY, macbook.maxY)
        XCTAssertEqual(zone.islandBounds.midX, macbook.midX)
        XCTAssertEqual(zone.noGo.height, 236)
    }

    func testIslandWiderThanTheScreenIsClamped() {
        let zone = NotchExclusionGeometry.zone(macbookInput(island: CGSize(width: 4000, height: 200)))
        XCTAssertLessThanOrEqual(zone.noGo.width, macbook.width)
        XCTAssertGreaterThanOrEqual(zone.noGo.minX, macbook.minX)
        XCTAssertLessThanOrEqual(zone.noGo.maxX, macbook.maxX)
    }

    // MARK: - The silhouette the lane reserves

    /// The lane is measured against what is drawn: the resting capsule, then the open panel. A lane
    /// measured against the closed capsule while the panel is open is a lane under the panel.
    func testTheReservedSilhouetteFollowsTheIslandState() {
        let closed = CGSize(width: 185, height: 32)
        let open = CGSize(width: 640, height: 236)
        XCTAssertEqual(
            NotchExclusionGeometry.islandSilhouette(hasHardwareNotch: true, closedSize: closed, openSize: open, isExpanded: false),
            closed)
        XCTAssertEqual(
            NotchExclusionGeometry.islandSilhouette(hasHardwareNotch: true, closedSize: closed, openSize: open, isExpanded: true),
            open)
        XCTAssertEqual(
            NotchExclusionGeometry.islandSilhouette(hasHardwareNotch: false, closedSize: closed, openSize: open, isExpanded: true),
            .zero,
            "no notch, so the island sits below the bar and reserves nothing")
    }

    func testAnOpenPanelNarrowsTheLanesOfTheSameDisplay() {
        let resting = NotchExclusionGeometry.zone(macbookInput(island: CGSize(width: 185, height: 32)))
        let open = NotchExclusionGeometry.zone(
            macbookInput(island: CGSize(width: 640, height: 236), expanded: true))
        XCTAssertGreaterThan(open.rightLane?.lowerX ?? 0, resting.rightLane?.lowerX ?? 0)
        XCTAssertLessThan(open.rightLane?.width ?? .infinity, resting.rightLane?.width ?? 0)
    }

    // MARK: - App menus wrapping past the notch

    func testMenusWrappingPastTheNotchLeaveNoLeftLane() {
        // The cutout ends at 848 and the island at 848.5, so 900 is past both.
        let zone = NotchExclusionGeometry.zone(macbookInput(menusMaxX: 900))
        XCTAssertTrue(zone.applicationMenuWrapsPastNotch)
        XCTAssertNil(zone.leftLane, "a drag into a collapsed lane grabs nothing")
        XCTAssertNotNil(zone.rightLane)
    }

    func testMenusEndingBeforeTheNotchKeepTheLeftLane() {
        let zone = NotchExclusionGeometry.zone(macbookInput(menusMaxX: 320))
        XCTAssertFalse(zone.applicationMenuWrapsPastNotch)
        XCTAssertEqual(zone.leftLane?.upperX, zone.noGo.minX - 24)
    }

    // MARK: - Fitting an item

    func testLaneFittingPrefersTheRightSide() {
        let zone = NotchExclusionGeometry.zone(macbookInput())
        let lane = zone.lane(fitting: 40)
        XCTAssertEqual(lane, zone.rightLane)
        XCTAssertTrue(zone.isClear(ofItemWidth: 40, at: lane!.lowerX + 20))
    }

    func testAnItemTooWideForEveryLaneHasNoLane() {
        let input = NotchExclusionInput(
            screenFrame: macbook,
            safeAreaTop: 32,
            auxiliaryLeftWidth: 664,
            auxiliaryRightWidth: 664,
            menuBarHeight: 32,
            applicationMenuMaxX: 700,          // wrapped: no left lane
            statusClusterMinX: 900,            // 900 − (848 + 24) = 28 pt of right lane
            islandSize: CGSize(width: 185, height: 32)
        )
        let zone = NotchExclusionGeometry.zone(input)
        // 900 − (848.5 + 24): the island is 0.5 pt wider than the cutout, so it owns the edge.
        XCTAssertEqual(zone.rightLane?.width, 27.5)
        XCTAssertNil(zone.lane(fitting: 120))
        XCTAssertNotNil(zone.lane(fitting: 24))
    }

    func testPointInsideNoGoIsNotClear() {
        let zone = NotchExclusionGeometry.zone(macbookInput())
        XCTAssertFalse(zone.isClearOfNoGo(zone.noGo.midX))
        XCTAssertTrue(zone.isClearOfNoGo(zone.rightLane!.upperX))
    }

    // MARK: - Hot-plug and clamshell

    func testHotPlugToANotchlessDisplayDropsTheCutoutAndKeepsLanesOnScreen() {
        let notched = NotchExclusionGeometry.zone(macbookInput())
        XCTAssertNotNil(notched.cutout)

        var moved = macbookInput(island: CGSize(width: 148, height: 28))
        moved.screenFrame = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        moved.safeAreaTop = 0
        moved.menuBarHeight = 24
        moved.auxiliaryLeftWidth = nil
        moved.auxiliaryRightWidth = nil
        moved.applicationMenuMaxX = 1512 + 400
        moved.statusClusterMinX = 1512 + 2200
        let zone = NotchExclusionGeometry.zone(moved)

        XCTAssertNil(zone.cutout)
        XCTAssertEqual(zone.rightLane?.lowerX, zone.noGo.maxX + 24)
        XCTAssertLessThanOrEqual(zone.rightLane!.upperX, moved.screenFrame.maxX)
        XCTAssertGreaterThanOrEqual(zone.leftLane!.lowerX, moved.screenFrame.minX)
    }

    func testMetricsConvenienceAgreesWithTheSpecOnANotchedPanel() {
        let metrics = NotchGeometry.metrics(
            screenWidth: macbook.width, safeAreaTop: 32,
            auxLeftWidth: 664, auxRightWidth: 664, menuBarHeight: 32
        )
        let zone = NotchExclusionGeometry.zone(
            forMetrics: metrics,
            in: macbook,
            menuBarHeight: 32,
            islandSize: metrics.closedSize,
            islandExpanded: false
        )
        XCTAssertEqual(zone.cutout?.width, metrics.closedSize.width)
        XCTAssertEqual(zone.noGo.width, metrics.closedSize.width)
    }

    func testMetricsConvenienceNeverInventsACutoutWithoutAHardwareNotch() {
        let metrics = NotchGeometry.metrics(
            screenWidth: 2560, safeAreaTop: 0,
            auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 24
        )
        let zone = NotchExclusionGeometry.zone(
            forMetrics: metrics,
            in: CGRect(x: 0, y: 0, width: 2560, height: 1440),
            menuBarHeight: 24,
            islandSize: CGSize(width: 148, height: 28),
            islandExpanded: false
        )
        XCTAssertNil(zone.cutout)
    }
}

private extension NotchExclusionZone {
    /// A lane is clear when an item of this width, centred at `x`, sits inside it.
    func isClear(ofItemWidth width: CGFloat, at x: CGFloat) -> Bool {
        let lane = lane(fitting: width)
        guard let lane else { return false }
        let lower = x - width / 2
        let upper = x + width / 2
        return lower >= lane.lowerX && upper <= lane.upperX
    }
}
