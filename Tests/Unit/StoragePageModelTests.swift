import XCTest

/// Phase 11.2 — capacity rules for the notch Storage page. The page must never turn a missing reading
/// into a full bar, and a genuinely full volume must still read as full.
final class StoragePageModelTests: XCTestCase {
    private func volume(_ path: String, _ name: String, total: Int64, free: Int64,
                        removable: Bool = false) -> DriveVolume {
        DriveVolume(mountPath: path, name: name, totalBytes: total, freeBytes: free,
                    isRemovable: removable, isInternal: !removable)
    }

    func testStartupVolumeLeadsAndOthersFollow() {
        let snapshot = StoragePageSnapshot(volumes: [
            volume("/Volumes/Backup", "Backup", total: 2_000_000_000, free: 1_000_000_000, removable: true),
            volume("/", "Macintosh HD", total: 1_000_000_000, free: 250_000_000),
            volume("/System/Volumes/Data", "Data", total: 1_000_000_000, free: 200_000_000)
        ])
        XCTAssertEqual(snapshot.startup?.mountPath, "/")
        XCTAssertEqual(snapshot.startup?.name, "Macintosh HD")
        XCTAssertEqual(snapshot.others.map(\.mountPath), ["/Volumes/Backup", "/System/Volumes/Data"])
        XCTAssertFalse((snapshot.others + [snapshot.startup].compactMap { $0 }).contains { $0.mountPath == "" })
    }

    func testDuplicateMountsAreDropped() {
        let snapshot = StoragePageSnapshot(volumes: [
            volume("/", "Macintosh HD", total: 100, free: 40),
            volume("/", "Macintosh HD", total: 999, free: 1)
        ])
        XCTAssertEqual(snapshot.startup?.totalBytes, 100)
        XCTAssertTrue(snapshot.others.isEmpty)
    }

    func testMissingStartupVolumeStaysUnavailableRatherThanZero() {
        let snapshot = StoragePageSnapshot(volumes: [
            volume("/Volumes/Stick", "Stick", total: 64_000_000_000, free: 32_000_000_000, removable: true)
        ])
        XCTAssertNil(snapshot.startup)
        XCTAssertEqual(snapshot.others.map(\.name), ["Stick"])
    }

    func testUsedFractionCoversTheProportionalBar() {
        let capacity = StorageVolumeCapacity(volume: volume("/", "Macintosh HD", total: 1_000, free: 250))
        XCTAssertEqual(capacity.usedBytes, 750)
        XCTAssertEqual(capacity.usedFraction, 0.75)
    }

    func testPurgeableFreeSpaceAboveTotalClampsToAnEmptyBar() {
        let capacity = StorageVolumeCapacity(volume: volume("/", "Macintosh HD", total: 1_000, free: 1_400))
        XCTAssertEqual(capacity.usedBytes, 0)
        XCTAssertEqual(capacity.usedFraction, 0)
    }

    func testZeroFreeIsAFullBarNotAnUnavailableReading() {
        let capacity = StorageVolumeCapacity(volume: volume("/", "Macintosh HD", total: 1_000, free: 0))
        XCTAssertTrue(capacity.isAvailable)
        XCTAssertEqual(capacity.usedBytes, 1_000)
        XCTAssertEqual(capacity.usedFraction, 1)
    }

    func testNoCapacityIsUnavailableNotAFullBar() {
        let capacity = StorageVolumeCapacity(volume: volume("/Volumes/Ghost", "Ghost", total: 0, free: 0))
        XCTAssertFalse(capacity.isAvailable)
        XCTAssertNil(capacity.usedFraction)
        XCTAssertEqual(capacity.usedBytes, 0)
    }

    func testNegativeReadingsClamp() {
        let capacity = StorageVolumeCapacity(mountPath: "/v", name: "V", totalBytes: -5, availableBytes: -9)
        XCTAssertFalse(capacity.isAvailable)
        XCTAssertEqual(capacity.usedBytes, 0)
        XCTAssertNil(capacity.usedFraction)
    }

    func testScanSummaryDistinguishesPartialResultsFromAFinishedRun() {
        let cancelled = StorageScanSummary(phase: .idle, wasCancelled: true, fileCount: 3,
                                          developerCount: 1, accessLimited: false)
        XCTAssertTrue(cancelled.isPartial)
        XCTAssertTrue(cancelled.hasResults)

        let finished = StorageScanSummary(phase: .done, wasCancelled: false, fileCount: 3,
                                          developerCount: 1, accessLimited: false)
        XCTAssertFalse(finished.isPartial)

        let emptyCancel = StorageScanSummary(phase: .idle, wasCancelled: true, fileCount: 0,
                                             developerCount: 0, accessLimited: true)
        XCTAssertFalse(emptyCancel.isPartial)
        XCTAssertTrue(emptyCancel.accessLimited)
    }
}
