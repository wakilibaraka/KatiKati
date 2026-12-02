import CoreGraphics
import XCTest
@testable import KatiKati

final class FunNotchEarWidgetTests: XCTestCase {
    func testThereAreExactlyThirteenWidgets() {
        XCTAssertEqual(FunNotchEarWidget.allCases.count, 13)
        XCTAssertEqual(Set(FunNotchEarWidget.allCases.map(\.rawValue)).count, 13)
        for widget in FunNotchEarWidget.allCases {
            XCTAssertFalse(widget.title.isEmpty)
            XCTAssertFalse(widget.symbol.isEmpty)
            XCTAssertGreaterThan(widget.minimumWidth, 0)
        }
    }

    func testLeadingAndTrailingDefaults() {
        XCTAssertEqual(FunNotchEarWidget.clock.defaultSide, .leading)
        XCTAssertEqual(FunNotchEarWidget.nowPlaying.defaultSide, .leading)
        XCTAssertEqual(FunNotchEarWidget.battery.defaultSide, .trailing)
        XCTAssertEqual(FunNotchEarWidget.cpu.defaultSide, .trailing)
    }

    func testPlanFillsBothEarsInCatalogOrder() {
        let plan = FunNotchEarPlanner.plan(enabled: FunNotchEarPlanner.allEnabled,
                                           leadingBudget: 300,
                                           trailingBudget: 300)
        // Catalog order, not the order the widgets were switched on.
        XCTAssertEqual(plan.leading, [.clock, .date, .focusTimer, .nextEvent, .nowPlaying, .weather])
        XCTAssertEqual(plan.trailing, [.battery, .cpu, .memory, .disk, .wifi, .moonPhase, .shelfCount])
        XCTAssertEqual(plan.all.count, 13)
    }

    func testPlanDropsWidgetsThatDoNotFitInsteadOfClippingThem() {
        let plan = FunNotchEarPlanner.plan(enabled: FunNotchEarPlanner.allEnabled,
                                           leadingBudget: 40,
                                           trailingBudget: 0)
        XCTAssertEqual(plan.leading, [.clock])
        XCTAssertTrue(plan.trailing.isEmpty)
    }

    func testPlanHonoursAPerWidgetSideOverride() {
        let plan = FunNotchEarPlanner.plan(enabled: [.battery, .clock],
                                           sides: [.battery: .leading, .clock: .trailing],
                                           leadingBudget: 100,
                                           trailingBudget: 100)
        XCTAssertEqual(plan.leading, [.battery])
        XCTAssertEqual(plan.trailing, [.clock])
    }

    func testClosedNotchNeverExceedsSixtyPoints() {
        XCTAssertTrue(FunNotchEarPolicy.fitsClosedNotch(height: 32))
        XCTAssertTrue(FunNotchEarPolicy.fitsClosedNotch(height: 60))
        XCTAssertFalse(FunNotchEarPolicy.fitsClosedNotch(height: 60.5))
        XCTAssertFalse(FunNotchEarPolicy.fitsClosedNotch(height: 96))
    }

    func testAnimationOnlyWhileExpandedAndMotionIsWelcome() {
        XCTAssertTrue(FunNotchEarPolicy.shouldAnimate(isExpanded: true, reduceMotion: false))
        XCTAssertFalse(FunNotchEarPolicy.shouldAnimate(isExpanded: true, reduceMotion: true))
        XCTAssertFalse(FunNotchEarPolicy.shouldAnimate(isExpanded: false, reduceMotion: false))
    }

    func testMoonPhaseFractionAndSymbol() {
        let newMoon = Date(timeIntervalSince1970: FunNotchMoon.referenceNewMoon)
        XCTAssertEqual(FunNotchMoon.phaseFraction(at: newMoon), 0, accuracy: 0.001)
        let full = newMoon.addingTimeInterval(FunNotchMoon.synodicMonth / 2)
        XCTAssertEqual(FunNotchMoon.phaseFraction(at: full), 0.5, accuracy: 0.001)
        XCTAssertEqual(FunNotchMoon.symbolName(forPhase: 0.5), "moonphase.full.moon")
        XCTAssertEqual(FunNotchMoon.symbolName(forPhase: 0), "moon.fill")
        // Wraps rather than going negative before the reference date.
        let before = newMoon.addingTimeInterval(-FunNotchMoon.synodicMonth / 4)
        XCTAssertEqual(FunNotchMoon.phaseFraction(at: before), 0.75, accuracy: 0.001)
    }

    func testFunNotchSkinGeometryStaysUnderSixtyWhileClosed() {
        let metrics = NotchMetrics(closedSize: CGSize(width: 185, height: 38), hasHardwareNotch: true)
        let closed = NotchGeometry.stageSize(for: .funNotch, isExpanded: false, isWide: false,
                                             metrics: metrics, closedSize: metrics.closedSize,
                                             openSize: NotchGeometry.openSize(for: .funNotch))
        XCTAssertLessThanOrEqual(closed.height, FunNotchEarPolicy.maxClosedHeight)
        XCTAssertGreaterThanOrEqual(closed.width, metrics.closedSize.width)

        let open = NotchGeometry.stageSize(for: .funNotch, isExpanded: true, isWide: false,
                                          metrics: metrics, closedSize: metrics.closedSize,
                                          openSize: NotchGeometry.openSize(for: .funNotch))
        XCTAssertEqual(open, NotchGeometry.openSize(for: .funNotch))
        XCTAssertGreaterThan(open.height, closed.height)
    }

    func testEarZonesExistOnlyWithRealHardware() {
        let notched = NotchMetrics(closedSize: CGSize(width: 185, height: 38), hasHardwareNotch: true,
                                   cameraKeepoutBox: CGRect(x: 12, y: 0, width: 160, height: 38))
        let zones = NotchLayoutSpec.earZones(metrics: notched, showsActivity: false)
        XCTAssertGreaterThan(zones.left.width, 0)
        XCTAssertGreaterThan(zones.right.width, 0)
        XCTAssertEqual(zones.left.width + zones.right.width + 160, 185, accuracy: 0.001)

        let external = NotchMetrics(closedSize: CGSize(width: 185, height: 32), hasHardwareNotch: false)
        let fake = NotchLayoutSpec.earZones(metrics: external, showsActivity: false)
        XCTAssertEqual(fake.left, .zero)
        XCTAssertEqual(fake.right, .zero)
    }
}
