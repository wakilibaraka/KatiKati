import CoreGraphics
import XCTest
@testable import KatiKati

final class WindowGeometryIncrementTests: XCTestCase {
    private let area = CGRect(x: 0, y: 0, width: 1000, height: 800)

    func testLargerGrowsEveryFreeEdgeByTheStep() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        let result = WindowGeometryIncrement.larger.frame(from: frame, in: area)
        XCTAssertEqual(result, CGRect(x: 80, y: 80, width: 440, height: 340))
    }

    func testLargerOnlyGrowsEdgesAwayFromTheWorkAreaBoundary() {
        let frame = CGRect(x: 0, y: 100, width: 400, height: 300)
        let result = WindowGeometryIncrement.larger.frame(from: frame, in: area)
        XCTAssertEqual(result, CGRect(x: 0, y: 80, width: 420, height: 340))
    }

    func testLargerIsANoOpWhenTheWindowAlreadyFillsTheWorkArea() {
        let frame = area
        XCTAssertEqual(WindowGeometryIncrement.larger.frame(from: frame, in: area), frame)
    }

    func testSmallerInsetsEveryEdgeByTheStep() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        let result = WindowGeometryIncrement.smaller.frame(from: frame, in: area)
        XCTAssertEqual(result, CGRect(x: 120, y: 120, width: 360, height: 260))
    }

    func testSmallerStopsAtTheMinimumSize() {
        let frame = CGRect(x: 100, y: 100, width: 120, height: 120)
        let result = WindowGeometryIncrement.smaller.frame(from: frame, in: area)
        XCTAssertEqual(result, CGRect(x: 100, y: 100, width: 100, height: 100))
    }

    func testGrowAndShrinkMoveOnlyTheirOwnEdge() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertEqual(WindowGeometryIncrement.growTop.frame(from: frame, in: area),
                       CGRect(x: 100, y: 100, width: 400, height: 320))
        XCTAssertEqual(WindowGeometryIncrement.growBottom.frame(from: frame, in: area),
                       CGRect(x: 100, y: 80, width: 400, height: 320))
        XCTAssertEqual(WindowGeometryIncrement.growLeft.frame(from: frame, in: area),
                       CGRect(x: 80, y: 100, width: 420, height: 300))
        XCTAssertEqual(WindowGeometryIncrement.growRight.frame(from: frame, in: area),
                       CGRect(x: 100, y: 100, width: 420, height: 300))
        XCTAssertEqual(WindowGeometryIncrement.shrinkTop.frame(from: frame, in: area),
                       CGRect(x: 100, y: 100, width: 400, height: 280))
        XCTAssertEqual(WindowGeometryIncrement.shrinkRight.frame(from: frame, in: area),
                       CGRect(x: 100, y: 100, width: 380, height: 300))
    }

    func testGrowClampsAtTheWorkAreaEdgeAndSettlesInsteadOfJittering() {
        let frame = CGRect(x: 100, y: 500, width: 400, height: 300)
        XCTAssertEqual(WindowGeometryIncrement.growTop.frame(from: frame, in: area), frame)
    }

    func testMoveShiftsByTheStepAndClampsInsideTheWorkArea() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertEqual(WindowGeometryIncrement.moveRight.frame(from: frame, in: area),
                       CGRect(x: 120, y: 100, width: 400, height: 300))
        XCTAssertEqual(WindowGeometryIncrement.moveUp.frame(from: frame, in: area),
                       CGRect(x: 100, y: 120, width: 400, height: 300))
        XCTAssertEqual(WindowGeometryIncrement.moveLeft.frame(from: frame, in: area),
                       CGRect(x: 80, y: 100, width: 400, height: 300))
        XCTAssertEqual(WindowGeometryIncrement.moveDown.frame(from: frame, in: area),
                       CGRect(x: 100, y: 80, width: 400, height: 300))
    }

    func testMoveStopsAtTheEdge() {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        XCTAssertEqual(WindowGeometryIncrement.moveLeft.frame(from: frame, in: area), frame)
        XCTAssertEqual(WindowGeometryIncrement.moveDown.frame(from: frame, in: area), frame)
    }

    func testMovePinsAnOversizedWindowToTheWorkAreaOrigin() {
        let frame = CGRect(x: 100, y: 100, width: 1200, height: 900)
        let result = WindowGeometryIncrement.moveRight.frame(from: frame, in: area)
        XCTAssertEqual(result.origin, area.origin)
        XCTAssertEqual(result.size, frame.size)
    }

    func testStepIsConfigurableAndDefaultsToTwenty() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
        let result = WindowGeometryIncrement.growRight.frame(from: frame, in: area, step: 50)
        XCTAssertEqual(result.width, 450)
        XCTAssertEqual(WindowGeometryIncrement.defaultStep, 20)
    }

    func testEveryCaseHasAnEdgeOrDirection() {
        for increment in WindowGeometryIncrement.allCases {
            XCTAssertEqual(increment.isMove, increment.resizeEdges == nil, "\(increment) misclassified")
        }
    }
}