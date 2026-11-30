import XCTest

final class AccessoryWindowPresentationTests: XCTestCase {
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 860)

    func testFirstPresentationCentersOnPreferredScreen() {
        let secondary = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        let result = AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: 0, y: 0, width: 520, height: 480),
            visibleFrames: [primary, secondary],
            preferredVisibleFrame: secondary,
            isFirstPresentation: true
        )

        XCTAssertEqual(result, CGRect(x: -860, y: 160, width: 520, height: 480))
    }

    func testValidFrameIsUnchanged() {
        XCTAssertNil(AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: 200, y: 120, width: 520, height: 480),
            visibleFrames: [primary],
            preferredVisibleFrame: primary,
            isFirstPresentation: false
        ))
    }

    func testUnreachableTitlebarIsClampedBackOnScreen() {
        let result = AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: 200, y: 850, width: 520, height: 480),
            visibleFrames: [primary],
            preferredVisibleFrame: primary,
            isFirstPresentation: false
        )

        XCTAssertEqual(result, CGRect(x: 200, y: 380, width: 520, height: 480))
    }

    func testCompletelyOffscreenFrameUsesPreferredScreen() {
        let result = AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: 4000, y: -2000, width: 520, height: 480),
            visibleFrames: [primary],
            preferredVisibleFrame: primary,
            isFirstPresentation: false
        )

        XCTAssertEqual(result, CGRect(x: 920, y: 0, width: 520, height: 480))
    }

    func testOversizedFrameShrinksToVisibleFrame() {
        let result = AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: -100, y: -100, width: 1800, height: 1000),
            visibleFrames: [primary],
            preferredVisibleFrame: primary,
            isFirstPresentation: false
        )

        XCTAssertEqual(result, primary)
    }

    func testExistingNegativeCoordinateScreenWinsByIntersection() {
        let secondary = CGRect(x: -1200, y: 0, width: 1200, height: 800)
        XCTAssertNil(AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: -900, y: 120, width: 520, height: 480),
            visibleFrames: [primary, secondary],
            preferredVisibleFrame: primary,
            isFirstPresentation: false
        ))
    }

    func testVisibleTitlebarDoesNotLeaveWindowUnderBottomDock() {
        let workArea = DockReserve.workArea(
            visible: primary, screen: primary, dock: CGRect(x: 320, y: 10, width: 800, height: 70)
        )
        let window = CGRect(x: 300, y: 30, width: 620, height: 500)
        XCTAssertEqual(AccessoryWindowPresentation.repairedFrame(
            windowFrame: window, visibleFrames: [workArea], preferredVisibleFrame: workArea,
            isFirstPresentation: false
        ), CGRect(x: 300, y: 80, width: 620, height: 500))
    }

    func testCentersInsideSideDockWorkAreaAndFitsSmallDisplay() {
        let display = CGRect(x: -900, y: 0, width: 900, height: 600)
        let workArea = DockReserve.workArea(
            visible: display, screen: display, dock: CGRect(x: -890, y: 120, width: 70, height: 360)
        )
        XCTAssertEqual(AccessoryWindowPresentation.repairedFrame(
            windowFrame: CGRect(x: 0, y: 0, width: 1080, height: 500), visibleFrames: [primary, workArea],
            preferredVisibleFrame: workArea, isFirstPresentation: true
        ), CGRect(x: -820, y: 50, width: 820, height: 500))
    }
}
