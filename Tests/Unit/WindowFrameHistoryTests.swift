import CoreGraphics
import XCTest
@testable import KatiKati

final class WindowFrameHistoryTests: XCTestCase {
    private let a = CGRect(x: 0, y: 0, width: 400, height: 300)
    private let b = CGRect(x: 0, y: 0, width: 800, height: 600)
    private let c = CGRect(x: 100, y: 100, width: 200, height: 200)

    func testUndoWalksBackThroughRecordedFrames() {
        var history = WindowFrameHistory()
        history.record(window: 7, frame: a)
        history.record(window: 7, frame: b)
        history.record(window: 7, frame: c)

        XCTAssertEqual(history.previousFrame(for: 7), b)
        XCTAssertEqual(history.undo(window: 7), b)
        XCTAssertEqual(history.currentFrame(for: 7), b)
        XCTAssertEqual(history.undo(window: 7), a)
        XCTAssertEqual(history.undo(window: 7), nil)
        XCTAssertEqual(history.currentFrame(for: 7), a)
    }

    func testFirstRecordedFrameIsTheInitialFrame() {
        var history = WindowFrameHistory()
        history.record(window: 3, frame: a)
        history.record(window: 3, frame: b)
        _ = history.undo(window: 3)
        XCTAssertEqual(history.initialFrame(for: 3), a)
        XCTAssertEqual(history.currentFrame(for: 3), a)
        XCTAssertEqual(history.previousFrame(for: 3), nil)
    }

    func testRecordingTheSameFrameTwiceAddsNoStep() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 1, frame: a)
        XCTAssertNil(history.undo(window: 1))
    }

    func testNearIdenticalFramesAreTreatedAsTheSameStep() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 1, frame: a.insetBy(dx: 1, dy: 1))
        XCTAssertNil(history.undo(window: 1))
    }

    func testUndoStackIsBounded() {
        var history = WindowFrameHistory()
        for step in 0...(WindowFrameHistory.maxDepth + 10) {
            history.record(window: 1, frame: CGRect(x: 0, y: 0, width: 200 + CGFloat(step) * 10, height: 200))
        }
        var undos = 0
        while history.undo(window: 1) != nil { undos += 1 }
        XCTAssertEqual(undos, WindowFrameHistory.maxDepth)
    }

    func testClearUndoTrailKeepsTheInitialFrame() {
        var history = WindowFrameHistory()
        history.record(window: 2, frame: a)
        history.record(window: 2, frame: b)
        history.clearUndoTrail(window: 2)
        XCTAssertNil(history.previousFrame(for: 2))
        XCTAssertEqual(history.initialFrame(for: 2), a)
        XCTAssertEqual(history.currentFrame(for: 2), b)
    }

    func testSynchronizingAfterRestoreDoesNotCreateAnUndoStep() {
        var history = WindowFrameHistory()
        history.record(window: 2, frame: a)
        history.record(window: 2, frame: b)
        XCTAssertEqual(history.undo(window: 2), a)
        history.synchronizeCurrentFrame(window: 2, frame: a)
        XCTAssertNil(history.undo(window: 2))
        XCTAssertEqual(history.currentFrame(for: 2), a)
    }

    func testForgetDropsEverythingForOneWindow() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 2, frame: b)
        history.forget(window: 1)
        XCTAssertNil(history.initialFrame(for: 1))
        XCTAssertNil(history.currentFrame(for: 1))
        XCTAssertEqual(history.initialFrame(for: 2), b)
        XCTAssertEqual(history.trackedWindowCount, 1)
    }

    func testPruneKeepsOnlyLivingWindows() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 2, frame: b)
        history.record(window: 2, frame: c)
        history.prune(keeping: [2])
        XCTAssertNil(history.currentFrame(for: 1))
        XCTAssertEqual(history.previousFrame(for: 2), b)
        XCTAssertEqual(history.initialFrame(for: 2), b)
    }

    func testWindowsAreIndependent() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 2, frame: b)
        XCTAssertEqual(history.undo(window: 1), nil)
        XCTAssertEqual(history.currentFrame(for: 2), b)
    }

    func testResetClearsEveryWindow() {
        var history = WindowFrameHistory()
        history.record(window: 1, frame: a)
        history.record(window: 2, frame: b)
        history.reset()
        XCTAssertEqual(history.trackedWindowCount, 0)
        XCTAssertNil(history.initialFrame(for: 1))
    }
}
