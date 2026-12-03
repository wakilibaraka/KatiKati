import XCTest

/// Phase 11.2 — the rules that keep one surface's scan out of another surface's way.
final class StorageScanRunTests: XCTestCase {
    func testBeginStartsOneRunAndRefusesASecond() {
        var gate = StorageScanRunGate()
        let owner = UUID()
        let token = gate.begin(owner: owner)
        XCTAssertNotNil(token)
        XCTAssertTrue(gate.isScanning)
        XCTAssertTrue(gate.isOwner(owner))
        XCTAssertTrue(gate.isCurrent(token: token!))
        XCTAssertNil(gate.begin(owner: UUID()), "a second surface cannot start a parallel walk")
        XCTAssertEqual(gate.current?.owner, owner)
    }

    func testCancelRefusesAForeignOwner() {
        var gate = StorageScanRunGate()
        let owner = UUID()
        let token = gate.begin(owner: owner)!
        XCTAssertFalse(gate.cancel(owner: UUID()), "closing the notch must not cancel the Side Deck")
        XCTAssertTrue(gate.isCurrent(token: token))
        XCTAssertTrue(gate.isScanning)
    }

    func testCancelByOwnerInvalidatesTheRun() {
        var gate = StorageScanRunGate()
        let owner = UUID()
        let token = gate.begin(owner: owner)!
        XCTAssertTrue(gate.cancel(owner: owner))
        XCTAssertFalse(gate.isCurrent(token: token), "late callbacks from a cancelled run are dropped")
        XCTAssertFalse(gate.isScanning)
        XCTAssertFalse(gate.finish(token: token), "a cancelled run cannot report completion")
    }

    func testRestartRejectsThePreviousRun() {
        var gate = StorageScanRunGate()
        let owner = UUID()
        let first = gate.begin(owner: owner)!
        XCTAssertTrue(gate.cancel(owner: owner))
        let second = gate.begin(owner: owner)!
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(gate.isCurrent(token: first))
        XCTAssertTrue(gate.isCurrent(token: second))
    }

    func testFinishOnlyAcceptsTheCurrentToken() {
        var gate = StorageScanRunGate()
        let owner = UUID()
        let token = gate.begin(owner: owner)!
        XCTAssertFalse(gate.finish(token: UUID()))
        XCTAssertTrue(gate.isScanning)
        XCTAssertTrue(gate.finish(token: token))
        XCTAssertFalse(gate.isScanning)
        XCTAssertFalse(gate.isOwner(owner))
        XCTAssertFalse(gate.finish(token: token), "a finished run cannot finish twice")
    }

    func testResetClearsWithoutReportingCancellation() {
        var gate = StorageScanRunGate()
        let token = gate.begin(owner: UUID())!
        gate.reset()
        XCTAssertFalse(gate.isScanning)
        XCTAssertFalse(gate.isCurrent(token: token))
    }
}
