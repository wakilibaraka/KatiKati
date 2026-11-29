import XCTest
@testable import KatiKati

final class SideDeckConfigTests: XCTestCase {
    func testDefaultsMatchTheDeckAsItShips() {
        let config = SideDeckConfig.standard
        XCTAssertEqual(config.side, .left)
        XCTAssertEqual(config.width, 400)
        XCTAssertFalse(config.edgeActivation, "edge activation stays opt-in")
        XCTAssertEqual(config.dwell, 0.18, accuracy: 0.0001)
        XCTAssertFalse(config.identityStrip, "the identity strip is off by default")
        XCTAssertFalse(config.mergedWeatherHandle)
    }

    func testValuesClampToTheSupportedRanges() {
        XCTAssertEqual(SideDeckConfig(width: 100).width, 360)
        XCTAssertEqual(SideDeckConfig(width: 900).width, 560)
        XCTAssertEqual(SideDeckConfig(dwell: 0).dwell, 0.08, accuracy: 0.0001)
        XCTAssertEqual(SideDeckConfig(dwell: 5).dwell, 0.6, accuracy: 0.0001)
    }

    func testPanelSitsBelowTheMenuBarAndAboveTheDockOnEitherSide() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let left = SideDeckConfig(side: .left).panelFrame(in: visible)
        XCTAssertEqual(left.minX, 8)
        XCTAssertEqual(left.minY, SideDeckConfig.bottomInset)
        XCTAssertEqual(left.height, visible.height - SideDeckConfig.topInset - SideDeckConfig.bottomInset)
        XCTAssertEqual(left.maxY, visible.maxY - SideDeckConfig.topInset, "the panel starts below the menu bar")

        let right = SideDeckConfig(side: .right).panelFrame(in: visible)
        XCTAssertEqual(right.maxX, visible.maxX - 8)
        XCTAssertEqual(right.width, 400)
        XCTAssertEqual(SideDeckConfig(side: .left).side.toggled, .right)
    }

    func testNarrowDisplayNeverLetsThePanelEscape() {
        let visible = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frame = SideDeckConfig(width: 560).panelFrame(in: visible)
        XCTAssertGreaterThanOrEqual(frame.minX, visible.minX)
        XCTAssertLessThanOrEqual(frame.maxX, visible.maxX)
    }

    func testBentoColumnsFollowTheContentWidthBreakpoints() {
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 1_200), 3)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 900), 3)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 899), 2)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 620), 2)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 619), 1)
    }

    func testReduceMotionDropsTheScaleButNotTheFade() {
        XCTAssertEqual(SideDeckConfig.entryScale(reduceMotion: false), 0.98)
        XCTAssertEqual(SideDeckConfig.entryScale(reduceMotion: true), 1)
    }

    // MARK: - RS-1: motion and metrics

    /// Entry and exit run along the same path: toward the edge the deck is docked to, never out of its centre.
    func testEntryTravelFollowsTheDockedEdge() {
        XCTAssertEqual(SideDeckConfig(side: .left).entryOffset(), -SideDeckMotion.standard.edgeTravel)
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset(), SideDeckMotion.standard.edgeTravel)
        XCTAssertEqual(SideDeckConfig(side: .left).entryOffset().sign, .minus)
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset().sign, .plus)
    }

    func testReduceMotionDropsTheTravelAndTheScaleButKeepsTheFade() {
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset(reduceMotion: true), 0)
        XCTAssertEqual(SideDeckMotion.standard.travel(reduceMotion: true), 0)
        XCTAssertEqual(SideDeckMotion.standard.scale(reduceMotion: true), 1)
        XCTAssertEqual(SideDeckMotion.standard.scale(reduceMotion: false), 0.98)
    }

    /// Every spring is a response plus a damping ratio, so both must stay in the range where they mean what
    /// the design says: no zero-response springs, no negative or over-unity damping.
    func testMotionValuesStayInTheSanityRange() {
        let motion = SideDeckMotion.standard
        for response in [motion.deckResponse, motion.pressResponse, motion.releaseResponse, motion.selectionResponse] {
            XCTAssertGreaterThan(response, 0)
            XCTAssertLessThanOrEqual(response, 1)
        }
        for damping in [motion.deckDamping, motion.pressDamping, motion.releaseDamping, motion.selectionDamping] {
            XCTAssertGreaterThan(damping, 0)
            XCTAssertLessThanOrEqual(damping, 1)
        }
        XCTAssertGreaterThan(motion.pressScale, 0.9)
        XCTAssertLessThan(motion.pressScale, 1)
        XCTAssertGreaterThan(motion.settleDelay, motion.deckResponse,
                             "the order-out must outlive the exit spring it is waiting for")
    }

    /// The view now derives its columns from the panel width; the breakpoints must be the ones SD-1 shipped.
    func testColumnsFromPanelWidthMatchTheContentBreakpoints() {
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 1_100), 3)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 620 + SideDeckMetrics.chromeWidth), 2)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 600), 1)
        XCTAssertEqual(SideDeckMetrics.railWidth + SideDeckMetrics.railGap + SideDeckMetrics.panelPadding * 2,
                       SideDeckMetrics.chromeWidth)
    }

    func testLegacyEdgeHoverMigratesOnceBehindAStamp() {
        let suite = "SideDeckConfigMigrationTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "com.katikati.drawer.edgeHover")

        let migrated = SideDeckConfig.migrating(from: defaults)
        XCTAssertTrue(migrated.edgeActivation)
        XCTAssertTrue(defaults.bool(forKey: SideDeckConfig.migrationKey))

        // Stamped: a choice made after the migration is never overwritten by the legacy key.
        defaults.set(false, forKey: SideDeckConfig.defaultsKey + ".edgeActivation")
        XCTAssertFalse(SideDeckConfig.migrating(from: defaults).edgeActivation)
    }

    func testRoundTripThroughDefaults() {
        let suite = "SideDeckConfigRoundTripTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let config = SideDeckConfig(side: .right, width: 480, edgeActivation: true, dwell: 0.3,
                                    identityStrip: true, mergedWeatherHandle: true)
        config.write(to: defaults)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults), config)
    }

    /// SD-8: the shared swap exchanges both edges at once, and is its own inverse.
    func testTheSharedSwapExchangesBothEdges() {
        let shipped = SideDeckEdgeSwap.Sides(deck: .left, edgeBar: .right)
        let swapped = SideDeckEdgeSwap.exchange(shipped)
        XCTAssertEqual(swapped.deck, .right)
        XCTAssertEqual(swapped.edgeBar, .left)
        XCTAssertEqual(SideDeckEdgeSwap.exchange(swapped), shipped, "applying the swap twice is the identity")

        let bothRight = SideDeckEdgeSwap.Sides(deck: .right, edgeBar: .right)
        XCTAssertEqual(SideDeckEdgeSwap.exchange(bothRight), bothRight,
                       "two surfaces already on one edge cannot exchange anything")
    }
}
