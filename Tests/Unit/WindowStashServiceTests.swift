import XCTest
@testable import KatiKati

/// Regression: revealing a second window used to replace the service's single restash task, so the
/// first revealed window never restashed. Each reveal now owns a timer keyed by window.
@MainActor
final class WindowStashServiceTests: XCTestCase {
    func testTwoRevealedWindowsBothRestashAfterThePointerLeaves() async {
        let timers = WindowRestashTimers(intervalNanoseconds: 10_000_000)
        var pointerInsideWindow = true
        var restashed: [Int] = []

        for key in [1, 2] {
            timers.schedule(key: key) {
                guard !pointerInsideWindow else { return false }
                restashed.append(key)
                return true
            }
        }
        XCTAssertEqual(timers.scheduledKeys, [1, 2], "both reveals must own a timer")

        pointerInsideWindow = false
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, restashed.count < 2 {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        XCTAssertEqual(Set(restashed), [1, 2], "the second reveal must not cancel the first window's restash")
        XCTAssertTrue(timers.scheduledKeys.isEmpty, "finished timers must release their windows")
    }

    func testReschedulingOneWindowLeavesTheOtherTimerRunning() {
        let timers = WindowRestashTimers(intervalNanoseconds: 60_000_000_000)
        for key in [1, 2] {
            timers.schedule(key: key) { false }
        }
        timers.schedule(key: 2) { false }

        XCTAssertEqual(timers.scheduledKeys, [1, 2])

        timers.cancel(key: 2)
        XCTAssertEqual(timers.scheduledKeys, [1])
        timers.cancelAll()
        XCTAssertTrue(timers.scheduledKeys.isEmpty)
    }
}
