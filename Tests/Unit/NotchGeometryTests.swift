import XCTest
@testable import KatiKati

// Phase 8b-7 — pure notch geometry: real notch, fake notch, odd inputs, panel placement.

final class NotchGeometryTests: XCTestCase {
    func testRealNotchWidthComesFromAuxiliaryAreas() {
        let m = NotchGeometry.metrics(screenWidth: 1512, safeAreaTop: 32, auxLeftWidth: 664, auxRightWidth: 664, menuBarHeight: 37)
        XCTAssertTrue(m.hasHardwareNotch)
        XCTAssertEqual(m.closedSize.width, 1512 - 664 - 664 + 4)
        XCTAssertEqual(m.closedSize.height, 32, "notch height = safe-area inset")
    }

    func testNotchlessDisplayGetsFakeNotchAtMenuBarHeight() {
        let m = NotchGeometry.metrics(screenWidth: 1920, safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 24)
        XCTAssertFalse(m.hasHardwareNotch)
        XCTAssertEqual(m.closedSize, CGSize(width: NotchGeometry.fallbackNotchWidth, height: 24))
    }

    func testUnknownMenuBarHeightFallsBack() {
        let m = NotchGeometry.metrics(screenWidth: 1920, safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 0)
        XCTAssertEqual(m.closedSize.height, NotchGeometry.fallbackHeight)
    }

    /// Nonsense auxiliary areas (overlapping, negative) must not produce a zero/negative width.
    func testBadAuxiliaryAreasFallBackToDefaultWidth() {
        for (l, r) in [(1000.0, 1000.0), (-5.0, 100.0)] {
            let m = NotchGeometry.metrics(screenWidth: 1500, safeAreaTop: 30, auxLeftWidth: l, auxRightWidth: r, menuBarHeight: 30)
            XCTAssertEqual(m.closedSize.width, NotchGeometry.fallbackNotchWidth, "\(l),\(r)")
        }
    }

    func testPanelIsTopCentredOnTheScreen() {
        let screen = CGRect(x: 100, y: 50, width: 1000, height: 700)
        let f = NotchGeometry.panelFrame(size: CGSize(width: 200, height: 30), in: screen)
        XCTAssertEqual(f, CGRect(x: 500, y: 720, width: 200, height: 30))
        XCTAssertEqual(f.maxY, screen.maxY, "flush with the top edge")
    }

    func testExpandedIslandFitsNarrowExternalDisplay() {
        let screen = CGRect(x: 0, y: 0, width: 600, height: 900)
        let metrics = NotchMetrics(closedSize: CGSize(width: 185, height: 24), hasHardwareNotch: false)
        let frame = NotchGeometry.stageFrame(
            for: .dynamicIsland, isExpanded: true, isWide: false, metrics: metrics,
            closedSize: metrics.closedSize, openSize: NotchGeometry.dynamicIslandOpenSize,
            screenBounds: screen, topInset: 0, menuBarHeight: 24
        )
        XCTAssertEqual(frame.width, 576)
        XCTAssertEqual(frame.minX, 12)
    }

    /// The Settings/guide demo draws the real silhouette: the skin's open panel, or the closed capsule.
    func testPreviewSizeFollowsTheSkinAndTheExpandedState() {
        XCTAssertEqual(NotchGeometry.openSize(for: .dynamicIsland), NotchGeometry.openSize)
        XCTAssertEqual(NotchGeometry.previewSize(for: .boring, expanded: true), NotchGeometry.openSize)
        XCTAssertEqual(NotchGeometry.previewSize(for: .dynamicIsland, expanded: true), NotchGeometry.openSize)
        XCTAssertEqual(NotchGeometry.previewSize(for: .classic, expanded: true), NotchGeometry.classicOpenSize)
        let closed = NotchGeometry.previewSize(for: .boring, expanded: false)
        XCTAssertEqual(closed, CGSize(width: NotchDesignSpec.fallbackClosedWidth, height: NotchDesignSpec.fallbackClosedHeight))
        XCTAssertEqual(closed, NotchGeometry.previewSize(for: .classic, expanded: false), "the closed capsule does not depend on the skin")
        XCTAssertLessThan(closed.height, NotchGeometry.previewSize(for: .boring, expanded: true).height)
    }

    func testClosedCapsuleGrowsOnlyWhenShowingActivity() {
        let m = NotchMetrics(closedSize: CGSize(width: 185, height: 32), hasHardwareNotch: true)
        XCTAssertEqual(NotchGeometry.closedCapsuleSize(m, showsActivity: false).width, 185)
        XCTAssertEqual(NotchGeometry.closedCapsuleSize(m, showsActivity: true).width, 185 + NotchGeometry.sneakSide * 2)
    }

    func testLiquidRestingSizeCoversNotchedAndFloatingCapsules() {
        let notched = NotchMetrics(closedSize: CGSize(width: 224, height: 54), hasHardwareNotch: true)
        XCTAssertEqual(NotchGeometry.liquidRestingSize(notched, showsActivity: false), CGSize(width: 224, height: 54))
        XCTAssertEqual(NotchGeometry.liquidRestingSize(notched, showsActivity: true), CGSize(width: 352, height: 54))
        XCTAssertEqual(NotchWingGeometry.liquidResting(metrics: notched).wingBudget, 56, accuracy: 0.01)

        let flat = NotchMetrics(closedSize: CGSize(width: 185, height: 24), hasHardwareNotch: false)
        XCTAssertEqual(NotchGeometry.liquidRestingSize(flat, showsActivity: false), NotchGeometry.liquidBaseSize)
        XCTAssertEqual(NotchGeometry.liquidRestingSize(flat, showsActivity: true),
                       CGSize(width: 148 + NotchGeometry.sneakSide * 2, height: 28))
    }

    func testStageSizeShrinksLiquidAndDynamicIslandWhenClosed() {
        let notched = NotchMetrics(closedSize: CGSize(width: 185, height: 38), hasHardwareNotch: true)
        let flat = NotchMetrics(closedSize: CGSize(width: 185, height: 24), hasHardwareNotch: false)
        let closedCapsule = NotchGeometry.closedCapsuleSize(notched, showsActivity: true)

        let liquidIdle = NotchGeometry.stageSize(
            for: .liquid, isExpanded: false, isWide: false, metrics: notched,
            closedSize: closedCapsule, openSize: NotchGeometry.liquidOpenSize, hasCompactActivity: false
        )
        let liquidCompact = NotchGeometry.stageSize(
            for: .liquid, isExpanded: false, isWide: false, metrics: notched,
            closedSize: closedCapsule, openSize: NotchGeometry.liquidOpenSize, hasCompactActivity: true
        )
        let liquidExpanded = NotchGeometry.stageSize(
            for: .liquid, isExpanded: true, isWide: false, metrics: notched,
            closedSize: closedCapsule, openSize: NotchGeometry.liquidOpenSize, hasCompactActivity: true
        )
        XCTAssertLessThanOrEqual(liquidIdle.height, 60)
        XCTAssertLessThanOrEqual(liquidCompact.height, 60)
        XCTAssertGreaterThanOrEqual(liquidExpanded.height, 220)
        XCTAssertLessThan(liquidIdle.width, liquidExpanded.width)

        let islandClosed = NotchGeometry.stageSize(
            for: .dynamicIsland, isExpanded: false, isWide: false, metrics: flat,
            closedSize: flat.closedSize, openSize: NotchGeometry.dynamicIslandOpenSize
        )
        let islandExpanded = NotchGeometry.stageSize(
            for: .dynamicIsland, isExpanded: true, isWide: false, metrics: flat,
            closedSize: flat.closedSize, openSize: NotchGeometry.dynamicIslandOpenSize
        )
        XCTAssertLessThanOrEqual(islandClosed.height, 60)
        XCTAssertEqual(islandExpanded.width, 704)
        XCTAssertEqual(islandExpanded.height, 240)
    }

    // MARK: - Phase 1.4 stage frame acceptance

    /// Fixture screens, not real displays: the plan's external-display case is unavailable here, so the
    /// bounds rules are pinned against synthetic widths (13" built-in, scaled, 27" external, 6K).
    private let fixtureScreens: [(name: String, width: CGFloat, height: CGFloat)] = [
        ("built-in 13\"", 1512, 982), ("scaled built-in", 1712, 1112),
        ("27\" external", 2560, 1440), ("6K", 3420, 2224),
    ]

    /// Plan 1.4: the collapsed backing window stays at or below 60 pt for every preset.
    func testEveryPresetKeepsASettledCollapsedStageAtOrBelowSixtyPoints() {
        for name in fixtureScreens {
            let bounds = CGRect(x: 0, y: 0, width: name.width, height: name.height)
            let real = NotchGeometry.metrics(screenWidth: name.width, safeAreaTop: 32,
                                             auxLeftWidth: name.width / 2 - 90, auxRightWidth: name.width / 2 - 90,
                                             menuBarHeight: 37)
            let flat = NotchGeometry.metrics(screenWidth: name.width, safeAreaTop: 0,
                                             auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 24)
            for skin in LiveIslandSkin.allCases {
                for (label, metrics) in [("real", real), ("fake", flat)] {
                    let frame = NotchGeometry.stageFrame(
                        for: skin, isExpanded: false, isWide: false, metrics: metrics,
                        closedSize: metrics.closedSize, openSize: NotchGeometry.liquidOpenSize,
                        screenBounds: bounds, topInset: metrics.closedSize.height,
                        menuBarHeight: 37)
                    XCTAssertLessThanOrEqual(frame.height, 60,
                        "\(skin) collapsed \(label) notch on \(name.name)")
                    let offset: CGFloat
                    if !metrics.hasHardwareNotch, skin.usesAdaptiveDashboard {
                        offset = 45
                    } else {
                        offset = !metrics.hasHardwareNotch && skin.usesIslandSurfaceEngine ? 37 : 0
                    }
                    XCTAssertEqual(frame.maxY, bounds.maxY - offset, "\(skin) on \(name.name)")
                    XCTAssertEqual(frame.midX, bounds.midX, accuracy: 0.5, "\(skin) on \(name.name) stays centred")
                    XCTAssertGreaterThanOrEqual(frame.minX, bounds.minX, "\(skin) on \(name.name) fits the screen")
                    XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX, "\(skin) on \(name.name) fits the screen")
                }
            }
        }
    }

    func testAdaptiveDashboardsKeepOneExternalAnchorAcrossExpansion() {
        let bounds = CGRect(x: -1440, y: -320, width: 1440, height: 2560)
        let metrics = NotchMetrics(closedSize: CGSize(width: 185, height: 24), hasHardwareNotch: false)
        for skin in [LiveIslandSkin.workspace, .lintel, .spacious] {
            for menuBarHeight in [CGFloat.zero, 30] {
                for expanded in [false, true] {
                    let frame = NotchGeometry.stageFrame(
                        for: skin, isExpanded: expanded, isWide: false, metrics: metrics,
                        closedSize: metrics.closedSize, openSize: skin.preferredExpandedSize,
                        screenBounds: bounds, topInset: 0, menuBarHeight: menuBarHeight
                    )
                    XCTAssertEqual(frame.maxY, bounds.maxY - menuBarHeight - 8)
                    XCTAssertTrue(bounds.contains(frame))
                }
            }
        }
    }

    func testAdaptivePlacementModesPreserveHUDAndHardwareFallbacks() {
        XCTAssertEqual(NotchDesign.attached.effective(for: .lintel, hasHardwareNotch: false), .attached)
        XCTAssertEqual(NotchDesign.hudOnly.effective(for: .lintel, hasHardwareNotch: true), .notch)
        XCTAssertEqual(NotchDesign.autoHide.effective(for: .classic, hasHardwareNotch: false), .notch)
        XCTAssertFalse(NotchDesign.autoHide.showsAdaptivePanel(expanded: false, hasActivity: false, hasHUD: false))
        XCTAssertTrue(NotchDesign.autoHide.showsAdaptivePanel(expanded: true, hasActivity: false, hasHUD: false))
        XCTAssertTrue(NotchDesign.autoHide.showsAdaptivePanel(expanded: false, hasActivity: true, hasHUD: false))
        XCTAssertFalse(NotchDesign.hudOnly.showsAdaptivePanel(expanded: true, hasActivity: true, hasHUD: false))
        XCTAssertTrue(NotchDesign.hudOnly.showsAdaptivePanel(expanded: false, hasActivity: false, hasHUD: true))

        let bounds = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let metrics = NotchMetrics(closedSize: CGSize(width: 185, height: 30), hasHardwareNotch: false)
        let frame = NotchGeometry.stageFrame(for: .spacious, isExpanded: true, isWide: false, metrics: metrics,
                                             closedSize: metrics.closedSize, openSize: .init(width: 820, height: 2000),
                                             screenBounds: bounds, topInset: 0, menuBarHeight: 30,
                                             attached: true, visibleBottom: 55)
        XCTAssertEqual(frame.maxY, 1440)
        XCTAssertEqual(frame.minY, 55)

        for barHeight: CGFloat in [0, 24] {
            for wide in [false, true] {
                let resting = NotchGeometry.stageFrame(
                    for: .spacious, isExpanded: false, isWide: wide, metrics: metrics,
                    closedSize: metrics.closedSize, openSize: .init(width: 820, height: 292),
                    screenBounds: bounds, topInset: 0, menuBarHeight: barHeight,
                    hasCompactActivity: false, attached: !wide
                )
                if barHeight > 0 {
                    XCTAssertEqual(resting.maxY, bounds.maxY)
                    XCTAssertEqual(resting.minY, bounds.maxY - barHeight)
                } else {
                    XCTAssertEqual(resting.maxY, bounds.maxY - 8)
                    XCTAssertEqual(resting.height, metrics.closedSize.height)
                }
            }
        }
    }

    /// Plan 1.4: a display change must re-derive the same anchored, centred, on-screen frame instead of
    /// leaving the window at its old size. This is the resize/hot-plug rule in pure form: the fixture is a
    /// pair of synthetic screens because only one physical display is attached here.
    func testResizeAndHotPlugRedriveTheSameAnchoredFrame() {
        let metrics = NotchGeometry.metrics(screenWidth: 1512, safeAreaTop: 32,
                                            auxLeftWidth: 576, auxRightWidth: 576, menuBarHeight: 37)
        for expanded in [false, true] {
            var widths: [CGFloat] = []
            for screen in fixtureScreens {
                let bounds = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
                let frame = NotchGeometry.stageFrame(
                    for: .dynamicIsland, isExpanded: expanded, isWide: false, metrics: metrics,
                    closedSize: metrics.closedSize, openSize: NotchGeometry.dynamicIslandOpenSize,
                    screenBounds: bounds, topInset: 32, menuBarHeight: 37)
                XCTAssertEqual(frame.maxY, bounds.maxY)
                XCTAssertEqual(frame.midX, bounds.midX, accuracy: 0.5)
                XCTAssertLessThanOrEqual(frame.width, screen.width, "must not exceed \(screen.name)")
                XCTAssertLessThanOrEqual(frame.minX, bounds.maxX)
                widths.append(frame.width)
            }
            if !expanded {
                XCTAssertEqual(Set(widths).count, 1, "a collapsed stage keeps one width across displays")
            }
        }
    }

    /// Plan 1.4: expansion must never produce a smaller backing window than the collapsed one, so the open
    /// spring always animates inside a window that already fits it.
    func testExpandedStageAlwaysGrows() {
        let bounds = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let metrics = NotchGeometry.metrics(screenWidth: 1512, safeAreaTop: 32,
                                            auxLeftWidth: 576, auxRightWidth: 576, menuBarHeight: 37)
        for skin in LiveIslandSkin.allCases {
            let closed = NotchGeometry.stageFrame(
                for: skin, isExpanded: false, isWide: false, metrics: metrics,
                closedSize: metrics.closedSize, openSize: NotchGeometry.liquidOpenSize,
                screenBounds: bounds, topInset: 32, menuBarHeight: 37)
            let open = NotchGeometry.stageFrame(
                for: skin, isExpanded: true, isWide: false, metrics: metrics,
                closedSize: metrics.closedSize, openSize: NotchGeometry.liquidOpenSize,
                screenBounds: bounds, topInset: 32, menuBarHeight: 37)
            XCTAssertGreaterThanOrEqual(open.height, closed.height, "\(skin) height")
            XCTAssertGreaterThanOrEqual(open.width, closed.width, "\(skin) width")
        }
    }
}
