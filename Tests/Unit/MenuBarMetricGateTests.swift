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

    func testOrderIsStableSoTwoIdenticalMomentsCompareEqual() {
        XCTAssertEqual(
            MenuBarMetricGate.plan(isMasterOn: true, laneFits: false, islandIsOpen: false,
                                   enabled: enabled, existing: ["memory", "cpu"]),
            MenuBarMetricGate.plan(isMasterOn: true, laneFits: false, islandIsOpen: false,
                                   enabled: enabled, existing: ["cpu", "memory"]))
    }
}
