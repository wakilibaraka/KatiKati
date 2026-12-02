import Foundation
import XCTest
@testable import KatiKati

final class SurfaceDelegationTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        suiteName = "SurfaceDelegationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Delegation

    func testNothingIsDelegatedByDefault() {
        let delegated = SurfaceDelegation.delegatedSurfaces(defaults: defaults, environment: [:])
        XCTAssertTrue(delegated.isEmpty)
        XCTAssertTrue(SurfaceDelegation.bridgeSurfaces(defaults: defaults, environment: [:]).isEmpty)
    }

    func testOneSurfaceDoesNotDragTheOthersAlong() {
        SurfaceDelegation.setDelegated(.wallpaper, true, defaults: defaults)
        XCTAssertTrue(SurfaceDelegation.isDelegated(.wallpaper, defaults: defaults, environment: [:]))
        XCTAssertFalse(SurfaceDelegation.isDelegated(.lockScreen, defaults: defaults, environment: [:]))
        XCTAssertEqual(
            SurfaceDelegation.bridgeSurfaces(defaults: defaults, environment: [:]),
            [.wallpaper]
        )
    }

    func testDebugSwitchForcesEverySurfaceOnThisMachine() {
        let environment = ["DOCK_SURFACES_DELEGATED": "1"]
        XCTAssertEqual(SurfaceDelegation.delegatedSurfaces(defaults: defaults, environment: environment).count, 4)
        // …without writing anyone's preference.
        XCTAssertEqual(
            SurfaceDelegation.delegatedSurfaces(defaults: defaults, environment: [:]).count, 0
        )
    }

    func testBridgeSurfacesMatchTheWireNames() {
        for surface in DelegatedSurface.allCases {
            XCTAssertEqual(surface.bridgeSurface.rawValue, surface.rawValue)
        }
    }

    /// The music panels sit on the desktop-icon layer next to the boxes, so the hand-off has to
    /// hide them too; a delegated desktop means no KatiKati painter at all.
    func testDelegatedDesktopStopsEveryDesktopPainter() {
        XCTAssertTrue(SurfaceDelegation.paintsDesktop(defaults: defaults, environment: [:]))
        SurfaceDelegation.setDelegated(.desktopWidgets, true, defaults: defaults)
        XCTAssertFalse(SurfaceDelegation.paintsDesktop(defaults: defaults, environment: [:]))
        SurfaceDelegation.setDelegated(.desktopWidgets, false, defaults: defaults)
        XCTAssertTrue(SurfaceDelegation.paintsDesktop(defaults: defaults, environment: [:]))
        // The machine-wide debug switch counts as a hand-off, so a live pass cannot paint twice.
        XCTAssertFalse(
            SurfaceDelegation.paintsDesktop(defaults: defaults, environment: ["DOCK_SURFACES_DELEGATED": "1"])
        )
    }

    // MARK: - Hand-off ordering

    func testReleaseNeedsTheRestoredURLsBeforeItIsPublished() {
        var coordinator = WallpaperHandoffCoordinator()
        XCTAssertEqual(coordinator.phase, .idle)
        XCTAssertTrue(coordinator.beginRelease(at: 1))
        XCTAssertEqual(coordinator.phase, .releasing)
        // A release with no restore behind it is still legal only through `released`; the engine
        // calls it after `restoreNow()`, and the URLs travel with it.
        XCTAssertTrue(coordinator.released(urls: ["A1": "file:///sea.jpg"], at: 2))
        XCTAssertEqual(coordinator.phase, .released)
        XCTAssertEqual(coordinator.displaysAwaitingRestore, ["A1"])
    }

    func testIllegalJumpsAreRefused() {
        var coordinator = WallpaperHandoffCoordinator()
        XCTAssertFalse(coordinator.released(urls: [:], at: 1), "released before releasing")
        XCTAssertFalse(coordinator.markOwned(at: 1), "owned before released")
        XCTAssertFalse(coordinator.beginReclaim(at: 1), "reclaim before released")

        XCTAssertTrue(coordinator.beginRelease(at: 2))
        XCTAssertFalse(coordinator.beginRelease(at: 3), "a release already in flight")
        XCTAssertTrue(coordinator.released(urls: ["A1": "file:///a.jpg"], at: 4))
        XCTAssertTrue(coordinator.markOwned(at: 5))
        XCTAssertEqual(coordinator.phase, .ownedByWijeti)
        XCTAssertTrue(coordinator.isReleased)
    }

    func testReclaimClearsNothingUntilItFinishes() {
        var coordinator = WallpaperHandoffCoordinator()
        XCTAssertTrue(coordinator.beginRelease(at: 1))
        XCTAssertTrue(coordinator.released(urls: ["A1": "file:///a.jpg"], at: 2))
        XCTAssertTrue(coordinator.beginReclaim(at: 3))
        XCTAssertEqual(coordinator.phase, .reclaiming)
        // The originals are still needed while reclaiming — they are what KatiKati captures back.
        XCTAssertEqual(coordinator.displaysAwaitingRestore, ["A1"])
        XCTAssertTrue(coordinator.finishReclaim(at: 4))
        XCTAssertEqual(coordinator.phase, .idle)
        XCTAssertTrue(coordinator.displaysAwaitingRestore.isEmpty)
    }

    func testRestoredCoordinatorKeepsAPublishedHandoff() {
        let published = WallpaperHandoff(phase: .released,
                                         originalURLsByDisplayUUID: ["A1": "file:///a.jpg"],
                                         changedAt: 9)
        let coordinator = WallpaperHandoffCoordinator(handoff: published)
        XCTAssertTrue(coordinator.isReleased)
        XCTAssertEqual(coordinator.displaysAwaitingRestore, ["A1"])
    }
}
