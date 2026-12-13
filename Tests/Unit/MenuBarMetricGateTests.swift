import XCTest

// TH-2 follow-up — which metric status items may exist. Compiled straight into the test target, like
// the lane model it feeds.

final class MenuBarMetricGateTests: XCTestCase {
    private let enabled = ["cpu", "memory"]
    private let both = ["cpu", "memory"]

    func testNoLaneRemovesEveryItemAndSaysWhy() {
        let plan = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: false, islandIsOpen: false,
            enabled: enabled, existing: both)
        XCTAssertEqual(plan.remove, both)
        XCTAssertEqual(plan.add, [])
        XCTAssertTrue(plan.isBlockedByLane, "the page needs a reason to show, not a silent empty bar")
    }

    func testMasterOffRemovesEveryItemButIsNotALaneProblem() {
        let plan = MenuBarMetricGate.plan(
            isMasterOn: false, laneFits: true, islandIsOpen: false,
            enabled: enabled, existing: both)
        XCTAssertEqual(plan.remove, both)
        XCTAssertFalse(plan.isBlockedByLane, "the user switched it off; the display is not at fault")
    }

    func testDisplayWithALaneGivesTheItemsBack() {
        // The moment after a display change: the items were removed, the lane is back.
        let plan = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: true, islandIsOpen: false,
            enabled: enabled, existing: [])
        XCTAssertEqual(plan.add, ["cpu", "memory"])
        XCTAssertEqual(plan.remove, [])
    }

    func testOpenIslandDefersNewItemsAndKeepsExistingOnes() {
        let deferred = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: true, islandIsOpen: true,
            enabled: enabled, existing: [])
        XCTAssertEqual(deferred.add, [], "a new item would land behind the open panel")
        XCTAssertTrue(deferred.isDeferredByIsland)

        let kept = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: true, islandIsOpen: true,
            enabled: enabled, existing: both)
        XCTAssertEqual(kept.remove, [], "opening the island must not make the bar flicker")
        XCTAssertFalse(kept.isDeferredByIsland)
    }

    func testIslandOpeningDoesNotHideAStaleItemButAnUnwantedOneStillGoes() {
        // The island is open and the user switches a metric off: the removal still happens, because
        // the island only ever defers a *new* item.
        let plan = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: true, islandIsOpen: true,
            enabled: ["cpu"], existing: both)
        XCTAssertEqual(plan.remove, ["memory"])
        XCTAssertEqual(plan.add, [])
    }

    func testNothingChangesWhenTheBarAlreadyMatches() {
        let plan = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: true, islandIsOpen: false,
            enabled: enabled, existing: both)
        XCTAssertEqual(plan, MenuBarMetricGatePlan(add: [], remove: [], isBlockedByLane: false,
                                                   isDeferredByIsland: false))
    }

    /// The two pure files agree on the no-room case. A 1512 pt display with a 160 pt cutout and a 48 pt
    /// clearance leaves a 6 pt right lane, which is narrower than the app's own 28 pt item; the gate
    /// must then remove the items and say why.
    func testANarrowDisplayLeavesNoLaneAndTheGateRemovesTheItems() {
        func input(applicationMenuMaxX: CGFloat, statusClusterMinX: CGFloat) -> NotchExclusionInput {
            NotchExclusionInput(
                screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                safeAreaTop: 32,
                auxiliaryLeftWidth: 676,
                auxiliaryRightWidth: 676,
                menuBarHeight: 32,
                applicationMenuMaxX: applicationMenuMaxX,
                statusClusterMinX: statusClusterMinX,
                islandSize: CGSize(width: 160, height: 32),
                clearance: 48)
        }

        // The front app's menus run past the notch, so the left lane is unusable, and the right lane
        // is 884…890 — 6 pt, narrower than the app's own 28 pt item. No lane, so the gate removes.
        let narrow = NotchExclusionGeometry.zone(input(applicationMenuMaxX: 900, statusClusterMinX: 890))
        XCTAssertTrue(narrow.applicationMenuWrapsPastNotch)
        XCTAssertNil(narrow.lane(fitting: 28), "6 pt of lane cannot hold a 28 pt item")

        let plan = MenuBarMetricGate.plan(
            isMasterOn: true, laneFits: narrow.lane(fitting: 28) != nil, islandIsOpen: false,
            enabled: enabled, existing: both)
        XCTAssertEqual(plan.remove, both)
        XCTAssertTrue(plan.isBlockedByLane)

        // The same bar with short app menus still has the left lane, so the items stay: a slot on
        // one side is enough, and the gate must not call this a blocked display.
        let leftOnly = NotchExclusionGeometry.zone(input(applicationMenuMaxX: 300, statusClusterMinX: 890))
        XCTAssertNotNil(leftOnly.lane(fitting: 28))
        XCTAssertEqual(
            MenuBarMetricGate.plan(isMasterOn: true, laneFits: leftOnly.lane(fitting: 28) != nil,
                                   islandIsOpen: false, enabled: enabled, existing: both).remove,
            [])

        // And a bar with room to the right of the notch keeps the items.
        let roomy = NotchExclusionGeometry.zone(input(applicationMenuMaxX: 300, statusClusterMinX: 1400))
        XCTAssertNotNil(roomy.lane(fitting: 28))
    }

    func testOrderIsStableSoTwoIdenticalMomentsCompareEqual() {
        XCTAssertEqual(
            MenuBarMetricGate.plan(isMasterOn: true, laneFits: false, islandIsOpen: false,
                                   enabled: enabled, existing: ["memory", "cpu"]),
            MenuBarMetricGate.plan(isMasterOn: true, laneFits: false, islandIsOpen: false,
                                   enabled: enabled, existing: ["cpu", "memory"]))
    }
}
