import CoreGraphics
import XCTest
@testable import KatiKati

final class WindowStashPlanTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let frame = CGRect(x: 100, y: 150, width: 400, height: 300)

    func testRecoveryUsesCurrentWorkAreaAfterDisplayRemoval() throws {
        let external = CGRect(x: 1000, y: 0, width: 1200, height: 900)
        let saved = CGRect(x: 1700, y: 500, width: 400, height: 300)
        XCTAssertEqual(WindowStashPlan.recoveryArea(for: saved, in: [area, external]), external)
        let remaining = try XCTUnwrap(WindowStashPlan.recoveryArea(for: saved, in: [area]))
        XCTAssertEqual(WindowFit.fitted(saved, into: remaining), CGRect(x: 600, y: 500, width: 400, height: 300))
        XCTAssertNil(WindowStashPlan.recoveryArea(for: saved, in: []))
    }

    func testLeftPlanLeavesASliverOnTheLeftEdge() {
        let plan = WindowStashPlan.plan(for: frame, in: area, edge: .left)
        XCTAssertEqual(plan?.edge, .left)
        XCTAssertEqual(plan?.revealedFrame, CGRect(x: 0, y: 150, width: 400, height: 300))
        XCTAssertEqual(plan?.stashedFrame.minX, -400 + WindowStashPlan.revealWidth)
        XCTAssertEqual(plan?.stashedFrame.maxX, WindowStashPlan.revealWidth)
        XCTAssertEqual(plan?.stashedFrame.height, 300)
    }

    func testRightPlanLeavesASliverOnTheRightEdge() {
        let plan = WindowStashPlan.plan(for: frame, in: area, edge: .right)
        XCTAssertEqual(plan?.edge, .right)
        XCTAssertEqual(plan?.revealedFrame, CGRect(x: 600, y: 150, width: 400, height: 300))
        XCTAssertEqual(plan?.stashedFrame.minX, area.maxX - WindowStashPlan.revealWidth)
        XCTAssertEqual(plan?.stashedFrame.intersection(area).width, WindowStashPlan.revealWidth)
    }

    func testEdgeFollowsTheNearestSide() {
        XCTAssertEqual(WindowStashPlan.closestEdge(to: CGRect(x: 20, y: 100, width: 300, height: 200), in: area), .left)
        XCTAssertEqual(WindowStashPlan.closestEdge(to: CGRect(x: 700, y: 100, width: 280, height: 200), in: area), .right)
        let plan = WindowStashPlan.plan(for: CGRect(x: 700, y: 100, width: 280, height: 200), in: area)
        XCTAssertEqual(plan?.edge, .right)
    }

    func testPlanRefusesWindowsWithNothingToHideOrNoGrip() {
        XCTAssertNil(WindowStashPlan.plan(for: CGRect(x: 0, y: 0, width: 1000, height: 400), in: area))
        XCTAssertNil(WindowStashPlan.plan(for: CGRect(x: 0, y: 0, width: 10, height: 400), in: area))
        XCTAssertNil(WindowStashPlan.plan(for: .zero, in: area))
        XCTAssertNil(WindowStashPlan.plan(for: frame, in: .zero))
    }

    func testRevealZoneHugsTheSliverNotTheWholeScreen() {
        let plan = WindowStashPlan.plan(for: frame, in: area, edge: .left)!
        XCTAssertTrue(plan.reveals(at: CGPoint(x: 1, y: 300)))
        XCTAssertTrue(plan.reveals(at: CGPoint(x: 20, y: 300)))
        XCTAssertFalse(plan.reveals(at: CGPoint(x: 500, y: 300)))
        XCTAssertFalse(plan.reveals(at: CGPoint(x: 1, y: 600)))
    }

    func testRightRevealZoneHugsTheRightSliver() {
        let plan = WindowStashPlan.plan(for: frame, in: area, edge: .right)!
        XCTAssertTrue(plan.reveals(at: CGPoint(x: 999, y: 300)))
        XCTAssertFalse(plan.reveals(at: CGPoint(x: 400, y: 300)))
    }

    func testRevealedFrameNeverCrossesTheOppositeEdge() {
        let wide = CGRect(x: 0, y: 100, width: area.width, height: 300)
        XCTAssertNil(WindowStashPlan.plan(for: wide, in: area, edge: .right))
        let narrower = CGRect(x: 50, y: 100, width: 900, height: 300)
        let right = WindowStashPlan.plan(for: narrower, in: area, edge: .right)
        XCTAssertEqual(right?.revealedFrame.maxX, area.maxX)
        XCTAssertEqual(right?.revealedFrame.width, 900)
    }

    func testPlanChosenEdgeMatchesTheEdgeItWillUse() {
        for edge in WindowStashEdge.allCases {
            let plan = WindowStashPlan.plan(for: frame, in: area, edge: edge)
            XCTAssertEqual(plan?.edge, edge)
            XCTAssertEqual(plan?.revealZone.intersection(area).isEmpty, false)
        }
    }
}