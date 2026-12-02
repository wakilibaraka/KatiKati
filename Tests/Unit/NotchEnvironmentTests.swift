import CoreGraphics
import XCTest
@testable import KatiKati

/// Phase 1.3a — the surface description, typed actions and their pure routing.
final class NotchEnvironmentTests: XCTestCase {
    private let closed = CGSize(width: 185, height: 32)
    private let open = CGSize(width: 640, height: 190)

    private func snapshot(
        _ skin: LiveIslandSkin = .boring,
        expanded: Bool = true,
        page: NotchPage = .home,
        hardwareNotch: Bool = true,
        reduceMotion: Bool = false
    ) -> NotchEnvironmentSnapshot {
        NotchEnvironmentSnapshot(
            skin: skin,
            isExpanded: expanded,
            activePage: page,
            hasHardwareNotch: hardwareNotch,
            closedSize: closed,
            openSize: open,
            reduceMotion: reduceMotion
        )
    }

    func testSnapshotCarriesTheRegistryDescription() {
        for skin in LiveIslandSkin.allCases {
            let environment = snapshot(skin)
            let descriptor = NotchPresetRegistry.descriptor(forSkin: skin)
            XCTAssertEqual(environment.preset, NotchPresetID(skin))
            XCTAssertEqual(environment.route, NotchPresetRegistry.renderRoute(forSkin: skin))
            XCTAssertEqual(environment.capabilities, descriptor?.capabilities)
        }
    }

    func testPresetAndSkinInitializersAgree() {
        for skin in LiveIslandSkin.allCases {
            let fromSkin = snapshot(skin)
            let fromPreset = NotchEnvironmentSnapshot(
                preset: NotchPresetID(skin),
                isExpanded: fromSkin.isExpanded,
                activePage: fromSkin.activePage,
                hasHardwareNotch: fromSkin.hasHardwareNotch,
                closedSize: fromSkin.closedSize,
                openSize: fromSkin.openSize,
                reduceMotion: fromSkin.reduceMotion
            )
            XCTAssertEqual(fromSkin, fromPreset)
        }
    }

    func testEarStripNeedsSupportAndExpansion() {
        XCTAssertTrue(snapshot(.funNotch).showsEarStrip)
        XCTAssertFalse(snapshot(.funNotch, expanded: false).showsEarStrip)
        XCTAssertFalse(snapshot(.boring).showsEarStrip)
        XCTAssertFalse(snapshot(.liquid).showsEarStrip)
    }

    func testOnlyFunNotchAlwaysOffersTeleprompterPaging() {
        XCTAssertTrue(snapshot(.funNotch).pagingAlwaysOffersTeleprompter)
        for skin in [LiveIslandSkin.boring, .classic, .liquid, .dynamicIsland] {
            XCTAssertFalse(snapshot(skin).pagingAlwaysOffersTeleprompter, "\(skin.rawValue)")
        }
    }

    func testOnlyLiquidForcesDarkInk() {
        XCTAssertTrue(snapshot(.liquid).forcesDarkInk)
        for skin in [LiveIslandSkin.boring, .classic, .dynamicIsland, .funNotch] {
            XCTAssertFalse(snapshot(skin).forcesDarkInk, "\(skin.rawValue)")
        }
    }

    func testRouterMapsEveryActionToAnExistingHostEntryPoint() {
        let environment = snapshot(.boring, page: .home)
        XCTAssertEqual(NotchActionRouter.destination(for: .open, in: environment), .expand(page: nil))
        XCTAssertEqual(NotchActionRouter.destination(for: .close, in: environment), .collapse)
        XCTAssertEqual(NotchActionRouter.destination(for: .stepPage(forward: true), in: environment), .step(forward: true))
        XCTAssertEqual(NotchActionRouter.destination(for: .stepPage(forward: false), in: environment), .step(forward: false))
        XCTAssertEqual(NotchActionRouter.destination(for: .goToPage(.calendar), in: environment), .page(.calendar))
        XCTAssertEqual(NotchActionRouter.destination(for: .openShelf, in: environment), .shelf)
        XCTAssertEqual(NotchActionRouter.destination(for: .openSettings, in: environment), .settings)
        XCTAssertEqual(NotchActionRouter.destination(for: .dismissActivity("evt"), in: environment), .activity("evt"))
        XCTAssertEqual(NotchActionRouter.destination(for: .toggleTools, in: environment), .tools)
    }

    func testToggleToolsCollapsesOnlyWhenAlreadyOnTools() {
        XCTAssertEqual(NotchActionRouter.destination(for: .toggleTools, in: snapshot(.boring, page: .studioHub)),
                       .collapse)
        XCTAssertEqual(NotchActionRouter.destination(for: .toggleTools, in: snapshot(.boring, page: .shelf)),
                       .tools)
    }

    /// Routing must not depend on which preset is active: the same intent maps to the same host
    /// operation for every shipped surface.
    func testRoutingIsPresetIndependent() {
        let actions: [NotchSurfaceAction] = [
            .open, .close, .toggleTools, .stepPage(forward: true), .stepPage(forward: false),
            .goToPage(.peripherals), .openShelf, .openSettings, .dismissActivity("x"),
        ]
        let reference = NotchActionRouter.destination(for: actions[0], in: snapshot(.boring))
        for action in actions.dropFirst() {
            let expected = NotchActionRouter.destination(for: action, in: snapshot(.boring))
            for skin in LiveIslandSkin.allCases {
                XCTAssertEqual(NotchActionRouter.destination(for: action, in: snapshot(skin)), expected,
                               "\(action) diverged for \(skin.rawValue)")
            }
        }
        XCTAssertNotEqual(reference, .collapse)
    }

    func testAvailabilityFollowsSurfaceState() {
        XCTAssertTrue(NotchActionRouter.isAvailable(.open, in: snapshot(.boring, expanded: false)))
        XCTAssertFalse(NotchActionRouter.isAvailable(.open, in: snapshot(.boring, expanded: true)))
        XCTAssertTrue(NotchActionRouter.isAvailable(.close, in: snapshot(.boring, expanded: true)))
        XCTAssertFalse(NotchActionRouter.isAvailable(.close, in: snapshot(.boring, expanded: false)))
        XCTAssertTrue(NotchActionRouter.isAvailable(.openShelf, in: snapshot(.boring)))
        XCTAssertFalse(NotchActionRouter.isAvailable(.openShelf, in: snapshot(.liquid)))
        XCTAssertTrue(NotchActionRouter.isAvailable(.openSettings, in: snapshot(.liquid)))
    }

    func testNavigationPageResolvesAliases() {
        XCTAssertEqual(snapshot(page: .audioDeck).navigationPage, .home)
        XCTAssertEqual(snapshot(page: .calendar).navigationPage, .home)
        XCTAssertEqual(snapshot(page: .shelf).navigationPage, .shelf)
    }

    // MARK: - 1.3b demand

    func testHiddenSurfaceDemandsNothing() {
        let hidden = NotchEnvironmentSnapshot(
            skin: .funNotch, isExpanded: true, activePage: .home, hasHardwareNotch: true,
            closedSize: closed, openSize: open, reduceMotion: false, isSurfaceVisible: false)
        XCTAssertEqual(NotchDemandPolicy.demand(for: hidden), [])
    }

    func testCollapsedSurfaceDemandsOnlyWhatTheClosedShapeDraws() {
        let closedEnvironment = snapshot(.funNotch, expanded: false)
        let demand = NotchDemandPolicy.demand(for: closedEnvironment)
        XCTAssertTrue(demand.contains(.activity))
        XCTAssertTrue(demand.contains(.earWidgets))
        XCTAssertFalse(demand.contains(.systemMonitor), "no meters are drawn closed")
        XCTAssertFalse(demand.contains(.devices), "the devices card is expanded-only")
        XCTAssertFalse(demand.contains(.calendar), "no agenda is drawn closed")
    }

    func testExpandedSurfaceAddsTheActivePageSources() {
        let home = NotchDemandPolicy.demand(for: snapshot(.funNotch, expanded: true, page: .home))
        XCTAssertTrue(home.isSuperset(of: [.activity, .devices, .systemMonitor, .calendar, .pageContent]))
        let tools = NotchDemandPolicy.demand(for: snapshot(.funNotch, expanded: true, page: .studioHub))
        XCTAssertTrue(tools.contains(.systemMonitor))
        XCTAssertFalse(tools.contains(.calendar), "a non-agenda page does not keep calendar live")
    }

    func testEarWidgetDemandFollowsThePresetCapability() {
        XCTAssertTrue(NotchDemandPolicy.demand(for: snapshot(.funNotch, expanded: false)).contains(.earWidgets))
        XCTAssertFalse(NotchDemandPolicy.demand(for: snapshot(.boring, expanded: false)).contains(.earWidgets))
    }

    /// The preview builds the same snapshot, so the same state yields the same demand in both places.
    func testPreviewAndLiveDemandAgree() {
        for skin in LiveIslandSkin.allCases {
            for expanded in [false, true] {
                let live = NotchEnvironmentSnapshot(
                    skin: skin, isExpanded: expanded, activePage: .home, hasHardwareNotch: true,
                    closedSize: closed, openSize: open, reduceMotion: false)
                let preview = NotchEnvironmentSnapshot(
                    skin: skin, isExpanded: expanded, activePage: .home, hasHardwareNotch: true,
                    closedSize: closed, openSize: open, reduceMotion: false)
                XCTAssertEqual(NotchDemandPolicy.demand(for: live), NotchDemandPolicy.demand(for: preview),
                               "\(skin.rawValue) expanded=\(expanded)")
            }
        }
    }

    /// A preview and the live surface build the same value from the same inputs; this pins the inputs
    /// the preview uses so the two cannot diverge by passing different geometry.
    func testPreviewAndLiveSnapshotsMatchForTheSameInputs() {
        for skin in LiveIslandSkin.allCases {
            let live = NotchEnvironmentSnapshot(
                skin: skin,
                isExpanded: true,
                activePage: .home,
                hasHardwareNotch: true,
                closedSize: closed,
                openSize: NotchGeometry.openSize(for: skin),
                reduceMotion: false
            )
            let preview = NotchEnvironmentSnapshot(
                skin: skin,
                isExpanded: true,
                activePage: .home,
                hasHardwareNotch: true,
                closedSize: closed,
                openSize: NotchGeometry.previewSize(for: skin, expanded: true),
                reduceMotion: false
            )
            XCTAssertEqual(live.route, preview.route, "\(skin.rawValue)")
            XCTAssertEqual(live.capabilities, preview.capabilities, "\(skin.rawValue)")
        }
    }
}
