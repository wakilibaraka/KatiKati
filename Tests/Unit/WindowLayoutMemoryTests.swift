import XCTest
@testable import KatiKati

final class WindowLayoutMemoryTests: XCTestCase {
    private func win(_ id: UInt32, _ x: CGFloat, _ y: CGFloat, w: CGFloat = 800, h: CGFloat = 600) -> WindowLayoutMemory.Window {
        .init(pid: 10, cgWindowID: id, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    func testTopologyKeyIsOrderIndependent() {
        XCTAssertEqual(WindowLayoutMemory.topologyKey(displayUUIDs: ["b", "a"]), WindowLayoutMemory.topologyKey(displayUUIDs: ["a", "b"]))
        XCTAssertNotEqual(WindowLayoutMemory.topologyKey(displayUUIDs: ["a"]), WindowLayoutMemory.topologyKey(displayUUIDs: ["a", "b"]))
    }

    func testPlanRestoresWindowsThatMoved() {
        var memory = WindowLayoutMemory()
        memory.record(topology: "AB", windows: [win(1, 2000, 100), win(2, 100, 100)])
        let moves = memory.plan(topology: "AB", current: [win(1, 40, 40), win(2, 100, 100)])
        XCTAssertEqual(moves, [.init(pid: 10, cgWindowID: 1, frame: CGRect(x: 2000, y: 100, width: 800, height: 600))])
    }

    func testSmallDriftIsIgnored() {
        var memory = WindowLayoutMemory()
        memory.record(topology: "A", windows: [win(1, 100, 100)])
        XCTAssertTrue(memory.plan(topology: "A", current: [win(1, 104, 96)]).isEmpty)
    }

    func testUnknownTopologyAndUnknownWindowsAreLeftAlone() {
        var memory = WindowLayoutMemory()
        memory.record(topology: "AB", windows: [win(1, 2000, 100)])
        XCTAssertTrue(memory.plan(topology: "A", current: [win(1, 0, 0)]).isEmpty)
        XCTAssertTrue(memory.plan(topology: "AB", current: [win(9, 0, 0)]).isEmpty)
    }

    func testRecordForgetsClosedWindows() {
        var memory = WindowLayoutMemory()
        memory.record(topology: "AB", windows: [win(1, 2000, 100), win(2, 100, 100)])
        memory.record(topology: "AB", windows: [win(2, 100, 100)])
        XCTAssertTrue(memory.plan(topology: "AB", current: [win(1, 0, 0)]).isEmpty)
    }

    func testOldestTopologyIsDropped() {
        var memory = WindowLayoutMemory()
        for i in 0...WindowLayoutMemory.topologyLimit { memory.record(topology: "T\(i)", windows: [win(1, CGFloat(i), 0)]) }
        XCTAssertNil(memory.layouts["T0"])
        XCTAssertNotNil(memory.layouts["T\(WindowLayoutMemory.topologyLimit)"])
    }

    func testEmptyRecordDoesNotWipeMemory() {
        var memory = WindowLayoutMemory()
        memory.record(topology: "AB", windows: [win(1, 2000, 100)])
        memory.record(topology: "AB", windows: [])
        XCTAssertEqual(memory.plan(topology: "AB", current: [win(1, 0, 0)]).count, 1)
    }

    // MARK: - LayoutRestoreTrigger (launch arm-once gate)

    func testLaunchSignatureRepeatsScheduleNothing() {
        var trigger = LayoutRestoreTrigger(launchSignature: "A")
        for _ in 0..<12 {
            XCTAssertFalse(trigger.shouldRestore(for: "A"))
        }
    }

    func testOneGenuineChangeSchedulesExactlyOneRestore() {
        var trigger = LayoutRestoreTrigger(launchSignature: "A")
        XCTAssertTrue(trigger.shouldRestore(for: "AB"))
        for _ in 0..<5 { XCTAssertFalse(trigger.shouldRestore(for: "AB")) }
    }

    func testReturningToTheLaunchSetIsNotARestore() {
        var trigger = LayoutRestoreTrigger(launchSignature: "A")
        XCTAssertTrue(trigger.shouldRestore(for: "AB"))
        // A phantom screen that appears at launch and disappears again must not restore anything.
        XCTAssertFalse(trigger.shouldRestore(for: "A"))
    }

    func testDistinctChangesEachSchedule() {
        var trigger = LayoutRestoreTrigger(launchSignature: "A")
        XCTAssertTrue(trigger.shouldRestore(for: "AB"))
        XCTAssertTrue(trigger.shouldRestore(for: "ABC"))
        XCTAssertFalse(trigger.shouldRestore(for: "ABC"))
    }

    func testSignatureIsOrderIndependentAndTracksSizeAndUUID() {
        let a = LayoutRestoreTrigger.Display(uuid: "a", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        let b = LayoutRestoreTrigger.Display(uuid: "b", frame: CGRect(x: 1920, y: 0, width: 1710, height: 1112))
        XCTAssertEqual(LayoutRestoreTrigger.signature(displays: [a, b]), LayoutRestoreTrigger.signature(displays: [b, a]))

        let resized = LayoutRestoreTrigger.Display(uuid: "b", frame: CGRect(x: 1920, y: 0, width: 1280, height: 800))
        XCTAssertNotEqual(LayoutRestoreTrigger.signature(displays: [a, b]), LayoutRestoreTrigger.signature(displays: [a, resized]))
        XCTAssertNotEqual(LayoutRestoreTrigger.signature(displays: [a]), LayoutRestoreTrigger.signature(displays: [a, b]))
    }

    func testCodableRoundTripPreservesLayoutsAndRecencyOrder() throws {
        var memory = WindowLayoutMemory()
        for i in 0..<WindowLayoutMemory.topologyLimit {
            memory.record(topology: "T\(i)", windows: [win(UInt32(i + 1), CGFloat(i * 100), 50)])
        }
        let data = try JSONEncoder().encode(memory)
        var decoded = try JSONDecoder().decode(WindowLayoutMemory.self, from: data)
        XCTAssertEqual(decoded, memory)

        let moves = decoded.plan(topology: "T0", current: [win(1, 10, 10)])
        XCTAssertEqual(moves, [.init(pid: 10, cgWindowID: 1, frame: CGRect(x: 0, y: 50, width: 800, height: 600))])

        // Recording one more topology should evict "T0" first because recency order survived decode.
        decoded.record(topology: "T_EXTRA", windows: [win(99, 500, 500)])
        XCTAssertNil(decoded.layouts["T0"])
        XCTAssertNotNil(decoded.layouts["T1"])
        XCTAssertNotNil(decoded.layouts["T_EXTRA"])
    }
}
