import CoreGraphics
import XCTest
@testable import KatiKati

final class NotchRestAnchorsTests: XCTestCase {
    private let gigabyte: UInt64 = 1_073_741_824

    func testFreeSpaceTextMatchesFinderStyleFormattedValue() {
        let bytes: UInt64 = 142 * gigabyte
        XCTAssertEqual(NotchRestAnchors.freeSpaceText(bytes: bytes),
                       ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        XCTAssertEqual(NotchRestAnchors.compactFreeSpaceText(bytes: bytes), "142G")
        XCTAssertEqual(NotchRestAnchors.compactFreeSpaceText(bytes: gigabyte * 3 / 2), "1.5G")
        XCTAssertEqual(NotchRestAnchors.compactFreeSpaceText(bytes: 512 * 1_048_576), "512M")
        XCTAssertEqual(NotchRestAnchors.compactFreeSpaceText(bytes: 0), "0M")
    }

    func testStorageLevelTintsOnlyUnderThresholds() {
        let hundred: UInt64 = 100 * gigabyte
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 50 * gigabyte, totalBytes: hundred), .normal)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 15 * gigabyte, totalBytes: hundred), .normal)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 14 * gigabyte, totalBytes: hundred), .warning)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 7 * gigabyte, totalBytes: hundred), .warning)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 6 * gigabyte, totalBytes: hundred), .critical)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 0, totalBytes: 0), .normal)
        XCTAssertEqual(NotchRestAnchors.storageLevel(freeBytes: 0, totalBytes: nil), .normal)
    }

    func testBatteryClaimFollowsLevelAndChargingGlyph() {
        XCTAssertNil(NotchRestAnchors.batteryClaim(.noBattery))
        let normal = NotchRestAnchors.batteryClaim(BatteryStatus(level: 84, isCharging: false, isPluggedIn: false))
        XCTAssertEqual(normal?.slot, .battery)
        XCTAssertEqual(normal?.symbol, "battery.75")
        XCTAssertEqual(normal?.text, "84%")
        XCTAssertNil(normal?.compactText)
        let charging = NotchRestAnchors.batteryClaim(BatteryStatus(level: 84, isCharging: true, isPluggedIn: true))
        XCTAssertEqual(charging?.symbol, "battery.100.bolt")
        let low = NotchRestAnchors.batteryClaim(BatteryStatus(level: 9, isCharging: false, isPluggedIn: false))
        XCTAssertEqual(low?.symbol, "battery.0")
    }

    func testAnchorClaimsResolveToStorageLeftBatteryRightAtDefault() {
        let claims = [
            NotchRestAnchors.storageClaim(freeBytes: 142 * gigabyte),
            NotchRestAnchors.batteryClaim(BatteryStatus(level: 84, isCharging: false, isPluggedIn: false))!,
        ]
        let geometry = NotchWingGeometry.notched(earWidth: 64, cameraKeepoutWidth: 183)
        let plan = NotchRestArbitrator.resolve(claims: claims, geometry: geometry)
        XCTAssertEqual(plan.left.slot, .storage)
        XCTAssertEqual(plan.right.slot, .battery)
        XCTAssertEqual(plan.right.presentation, .full(symbol: "battery.75", text: "84%"))
        // The narrow 56 pt notched wing fits the compact storage label rather than clipping the full one.
        XCTAssertEqual(plan.left.presentation, .compact(symbol: "internaldrive", text: "142G"))
        XCTAssertLessThanOrEqual(plan.left.usedWidth, geometry.wingBudget)
        XCTAssertLessThanOrEqual(plan.right.usedWidth, geometry.wingBudget)

        // A wider notchless capsule fits the full label.
        let wide = NotchRestArbitrator.resolve(claims: claims, geometry: NotchWingGeometry.notchless(capsuleWidth: 420))
        XCTAssertEqual(wide.left.presentation, .full(symbol: "internaldrive", text: NotchRestAnchors.freeSpaceText(bytes: 142 * gigabyte)))
    }

    func testMissingBatteryLeavesRightWingEmptyNotBroken() {
        let claims = [NotchRestAnchors.storageClaim(freeBytes: 142 * gigabyte)]
        let plan = NotchRestArbitrator.resolve(claims: claims, geometry: NotchWingGeometry.notchless(capsuleWidth: 320))
        XCTAssertEqual(plan.left.slot, .storage)
        XCTAssertNil(plan.right.presentation)
        XCTAssertEqual(plan.right.usedWidth, 0)
    }
}
