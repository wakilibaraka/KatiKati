import CoreGraphics
import XCTest

/// Plan 1.4: the backing-window policy is deterministic. These tests pin the rules the controller used to
/// hold inline — grow before expanding, shrink only after the closing transition settles, and a newer
/// intent invalidates older deadline work.
final class NotchStageTransitionTests: XCTestCase {
    private let closed = CGRect(x: 525, y: 0, width: 660, height: 60)
    private let open = CGRect(x: 525, y: 0, width: 660, height: 236)

    func testOpeningGrowsImmediately() {
        var stage = NotchStageTransition()
        XCTAssertEqual(stage.request(target: open, currentFrame: closed, delay: 0.5),
                       .applyNow(open))
        XCTAssertFalse(stage.hasPendingShrink)
    }

    func testClosingWaitsForTheTransitionToSettle() {
        var stage = NotchStageTransition()
        let decision = stage.request(target: closed, currentFrame: open, delay: 0.42)
        guard case .scheduleShrink(let frame, let delay, let token) = decision else {
            return XCTFail("a shrink must be scheduled, not applied inside the open window")
        }
        XCTAssertEqual(frame, closed)
        XCTAssertEqual(delay, 0.42, accuracy: 0.0001)
        XCTAssertEqual(stage.deadlineFired(token: token), closed)
        XCTAssertFalse(stage.hasPendingShrink)
    }

    func testRepeatedCloseKeepsOneDeadline() {
        var stage = NotchStageTransition()
        let first = stage.request(target: closed, currentFrame: open, delay: 0.42)
        guard case .scheduleShrink(_, _, let token) = first else { return XCTFail("expected a shrink") }
        // The same request arriving again on the next hover tick must not restart the deadline.
        XCTAssertEqual(stage.request(target: closed, currentFrame: open, delay: 0.42), .unchanged)
        XCTAssertEqual(stage.deadlineFired(token: token), closed, "the original deadline still owns the shrink")
    }

    /// Open → close → open. The reopen must apply at once and the older deadline must be dead, otherwise the
    /// window snaps back to the collapsed frame mid-spring.
    func testReopenInvalidatesTheOlderShrink() {
        var stage = NotchStageTransition()
        let first = stage.request(target: closed, currentFrame: open, delay: 0.42)
        guard case .scheduleShrink(_, _, let staleToken) = first else { return XCTFail("expected a shrink") }
        XCTAssertEqual(stage.request(target: open, currentFrame: open, delay: 0.42), .unchanged,
                       "already open at the open frame")
        XCTAssertNil(stage.deadlineFired(token: staleToken), "the stale deadline must not resize the window")
    }

    func testNewerCollapsedIntentReplacesTheOlderOne() {
        var stage = NotchStageTransition()
        let narrow = CGRect(x: 660, y: 0, width: 386, height: 60)
        let first = stage.request(target: closed, currentFrame: open, delay: 0.42)
        guard case .scheduleShrink(_, _, let staleToken) = first else { return XCTFail("expected a shrink") }
        guard case .scheduleShrink(let frame, _, let liveToken) = stage.request(
            target: narrow, currentFrame: open, delay: 0.42) else {
            return XCTFail("a different target must schedule its own deadline")
        }
        XCTAssertEqual(frame, narrow)
        XCTAssertNotEqual(liveToken, staleToken)
        XCTAssertNil(stage.deadlineFired(token: staleToken))
        XCTAssertEqual(stage.deadlineFired(token: liveToken), narrow)
    }

    func testImmediateSyncSkipsTheWait() {
        var stage = NotchStageTransition()
        XCTAssertEqual(stage.request(target: closed, currentFrame: open, delay: 0.42, immediate: true),
                       .applyNow(closed))
        XCTAssertFalse(stage.hasPendingShrink)
    }

    func testUnchangedFrameIsNotApplied() {
        var stage = NotchStageTransition()
        XCTAssertEqual(stage.request(target: open, currentFrame: open, delay: 0.42), .unchanged)
    }

    func testCancelPendingDropsTheDeadline() {
        var stage = NotchStageTransition()
        let decision = stage.request(target: closed, currentFrame: open, delay: 0.42)
        guard case .scheduleShrink(_, _, let token) = decision else { return XCTFail("expected a shrink") }
        XCTAssertEqual(stage.cancelPending(), token)
        XCTAssertNil(stage.deadlineFired(token: token))
        XCTAssertFalse(stage.hasPendingShrink)
    }

    // MARK: - Reduce Motion

    func testReduceMotionSettlesTheWindowSooner() {
        for route in [NotchPresetRenderRoute.legacy, .liquidShell, .islandSurface, .funNotchShell] {
            let spring = NotchStageMotion.shrinkDelay(route: route, closeResponse: 0.34, reduceMotion: false)
            let reduced = NotchStageMotion.shrinkDelay(route: route, closeResponse: 0.34, reduceMotion: true)
            XCTAssertLessThanOrEqual(reduced, NotchMotionSpec.reducedMotionDuration + 0.05 + 0.0001,
                                     "\(route) must not wait out a spring it is not drawing")
            XCTAssertLessThan(reduced, spring, "\(route) reduced-motion close settles before the spring")
        }
    }

    func testStandardMotionKeepsTheSettledSpringDelay() {
        XCTAssertEqual(NotchStageMotion.shrinkDelay(route: .liquidShell, closeResponse: 0.34, reduceMotion: false),
                       0.55, accuracy: 0.0001)
        XCTAssertEqual(NotchStageMotion.shrinkDelay(route: .legacy, closeResponse: 0.34, reduceMotion: false),
                       0.44, accuracy: 0.0001)
    }
}
