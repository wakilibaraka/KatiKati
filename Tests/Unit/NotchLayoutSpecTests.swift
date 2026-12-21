import XCTest
@testable import KatiKati

// Boring-look notch skin — pure layout numbers, panel selection and the week strip.

final class NotchLayoutSpecTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func testNativeWidgetCatalogResolvesAdditionalWidgetsOnTheirSurfaces() {
        for kind in [FunNotchTileKind.mediaScrubber, .wifi, .devices, .agents, .recentShelf] {
            XCTAssertEqual(NotchWidgetPages.kind(for: NotchWidgetPages.id(for: kind)), kind)
        }
        XCTAssertTrue(NotchWidgetPages.supportsDock(.mediaScrubber))
        XCTAssertTrue(NotchWidgetPages.supportsDock(.wifi))
        XCTAssertFalse(NotchWidgetPages.supportsDock(.recentShelf))
    }

    func testOpenSizeIsTheReferenceProportion() {
        XCTAssertEqual(NotchLayoutSpec.openSize, CGSize(width: 640, height: 190))
        XCTAssertEqual(NotchGeometry.openSize(for: .boring), CGSize(width: 640, height: 190))
        XCTAssertEqual(NotchGeometry.openSize(for: .classic), CGSize(width: 480, height: 190), "compact keeps its 480 pt width; the height matches the reference so native-type pages fit")
        XCTAssertEqual(NotchGeometry.openSize(for: .classic).width, 480, "the compact width every saved preset expects")
    }

    func testOpenPanelNeverExceedsScreen() {
        XCTAssertEqual(NotchLayoutSpec.openPanelSize(screenWidth: 1710, closedWidth: 185).width, 640)
        XCTAssertEqual(NotchLayoutSpec.openPanelSize(screenWidth: 500, closedWidth: 185).width, 476)
        XCTAssertEqual(NotchLayoutSpec.openPanelSize(screenWidth: 100, closedWidth: 185).width, 185, "never narrower than the notch")
    }

    // NP-2: the page pill replaced nine icons; it has to fit the ear the header leaves beside the camera.
    func testPagePillAndRightClusterFitBesideTheCutout() {
        for closed in [CGFloat(185), 212] {
            XCTAssertTrue(NotchPageChrome.fits(openWidth: 640, closedWidth: closed), "closed \(closed)")
            XCTAssertGreaterThanOrEqual(NotchPageChrome.leftEarWidth(openWidth: 640, closedWidth: closed),
                                        NotchPageChrome.pillWidth())
        }
        XCTAssertEqual(NotchPageChrome.leftEarWidth(openWidth: 100, closedWidth: 185), 0)
        XCTAssertEqual(NotchPageChrome.leftEarWidth(openWidth: 640, closedWidth: 185),
                       (640 - 185) / 2 - 4, accuracy: 0.001)
        XCTAssertGreaterThan(NotchPageChrome.pillHeight, 0)
    }

    func testHeaderHeightFollowsNotchButFitsButtons() {
        XCTAssertEqual(NotchLayoutSpec.headerHeight(closedHeight: 32), 32)
        XCTAssertEqual(NotchLayoutSpec.headerHeight(closedHeight: 10), NotchLayoutSpec.headerButtonSize)
    }

    func testMusicOrIdleShowsThePlayerNeverTheClock() {
        XCTAssertEqual(NotchLayoutSpec.panels(activityKind: .music, calendarEnabled: true), .init(left: .music, showsCalendar: true))
        XCTAssertEqual(NotchLayoutSpec.panels(activityKind: .clock, calendarEnabled: true).left, .music)
        for kind in LiveActivityKind.allCases where kind != .music && kind != .clock {
            XCTAssertEqual(NotchLayoutSpec.panels(activityKind: kind, calendarEnabled: false), .init(left: .activity, showsCalendar: false))
        }
    }

    func testEarZonesFlankTheCutoutAndGrowWithTheActivity() {
        let m = NotchGeometry.metrics(screenWidth: 1710, safeAreaTop: 32, auxLeftWidth: 760, auxRightWidth: 760, menuBarHeight: 32)
        XCTAssertTrue(m.hasHardwareNotch)
        let idle = NotchLayoutSpec.earZones(metrics: m, showsActivity: false)
        let live = NotchLayoutSpec.earZones(metrics: m, showsActivity: true)
        XCTAssertEqual(idle.left.maxX, m.cameraKeepoutBox.minX)
        XCTAssertEqual(idle.right.minX, m.cameraKeepoutBox.maxX)
        XCTAssertEqual(idle.right.maxX, m.closedSize.width, accuracy: 0.001)
        XCTAssertEqual(live.left.width, idle.left.width + NotchGeometry.sneakSide)
        XCTAssertEqual(live.right.width, idle.right.width + NotchGeometry.sneakSide, accuracy: 0.001)
        XCTAssertEqual(live.left.height, m.closedSize.height)
    }

    func testEarZonesAreEmptyOnAFakeNotch() {
        let m = NotchGeometry.metrics(screenWidth: 1920, safeAreaTop: 0, auxLeftWidth: nil, auxRightWidth: nil, menuBarHeight: 24)
        XCTAssertEqual(NotchLayoutSpec.earZones(metrics: m, showsActivity: true), .init(left: .zero, right: .zero))
    }

    func testWeekStripHasSevenDaysTodayInTheMiddle() {
        let now = Date(timeIntervalSince1970: 1_776_000_000) // mid-April 2026
        let strip = NotchLayoutSpec.weekStrip(now: now, calendar: utc)
        XCTAssertEqual(strip.count, 7)
        XCTAssertEqual(strip.filter(\.isToday).count, 1)
        XCTAssertTrue(strip[3].isToday)
        XCTAssertEqual(strip[3].dayNumber, utc.component(.day, from: now))
        for i in 1..<7 {
            XCTAssertEqual(utc.dateComponents([.day], from: strip[i - 1].date, to: strip[i].date).day, 1)
        }
    }

    func testLiquidPresetAndShapeTargetsSupportNotchAndExternalDisplays() {
        XCTAssertTrue(NotchShellPreset.allCases.contains(.liquid))
        XCTAssertEqual(NotchGeometry.openSize(for: .liquid), NotchGeometry.liquidOpenSize)

        let notchedIdle = LiquidShapeTargets.resting(mode: .idle, notchHalfWidth: 92.5, notchHeight: 32, hasHardwareNotch: true)
        XCTAssertEqual(notchedIdle.kBezel, 6.0)
        XCTAssertEqual(notchedIdle.mainHalfWidth, 92.5)

        let externalPill = LiquidShapeTargets.resting(mode: .idle, notchHalfWidth: 92.5, notchHeight: 24, hasHardwareNotch: false)
        XCTAssertEqual(externalPill.kBezel, 0.0, "External display renders a floating pill with no bezel flare")
        XCTAssertEqual(externalPill.mainHalfWidth, 74.0)

        let cardState = LiquidShapeTargets.resting(mode: .card, notchHalfWidth: 92.5, notchHeight: 32, hasHardwareNotch: true)
        let uniforms = LiquidShapeUniforms(
            state: cardState,
            viewSize: SIMD2(640, 220),
            scale: 2,
            notchHalfWidth: 91.5,
            notchHeight: 31
        )
        XCTAssertEqual(LiquidShapeSDF.hit(SIMD2(320, 80), uniforms), .card)
        XCTAssertNil(LiquidShapeSDF.hit(SIMD2(20, 20), uniforms))

        let lab = LiquidOKLab.fromSRGB(SIMD3(1, 0, 0))
        let roundTrip = LiquidOKLab.toSRGB(L: lab.x, a: lab.y, b: lab.z)
        XCTAssertEqual(roundTrip.x, 1, accuracy: 0.02)
        XCTAssertEqual(roundTrip.y, 0, accuracy: 0.02)
    }

    func testLiquidExtrasESPNParserAndWallpaperBackup() throws {
        let json = """
        {"events":[{"id":"401","status":{"type":{"state":"in","shortDetail":"Q3 4:12"}},"competitions":[{"competitors":[
          {"homeAway":"home","score":"88","team":{"abbreviation":"LAL"}},
          {"homeAway":"away","score":"84","team":{"abbreviation":"BOS"}}
        ]}]}]}
        """
        let scores = LiquidESPNParser.parseScoreboard(Data(json.utf8), league: .nba)
        XCTAssertEqual(scores.count, 1)
        XCTAssertEqual(scores[0].homeAbbrev, "LAL")
        XCTAssertEqual(scores[0].awayAbbrev, "BOS")
        XCTAssertEqual(scores[0].homeScore, "88")
        XCTAssertTrue(scores[0].isLive)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lq5-wp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try LiquidWallpaperBackup.saveOriginalPath("/Library/Desktop Pictures/Sequoia.heic", in: tmp)
        try LiquidWallpaperBackup.saveOriginalPath("/should/not/overwrite.heic", in: tmp)
        XCTAssertEqual(LiquidWallpaperBackup.consumeOriginalPath(in: tmp), "/Library/Desktop Pictures/Sequoia.heic")
        XCTAssertNil(LiquidWallpaperBackup.consumeOriginalPath(in: tmp))
    }

    func testNotchDisplaySkinPerDisplayResolution() {
        let suite = "test.notchDisplaySkin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(
            NotchDisplaySkin.resolve(display: "1", fallback: .liquid, stored: NotchDisplaySkin.stored(defaults)),
            .liquid
        )
        NotchDisplaySkin.set(.boring, for: "1", defaults)
        NotchDisplaySkin.set(.dynamicIsland, for: "uuid-ext", defaults)
        let stored = NotchDisplaySkin.stored(defaults)
        XCTAssertEqual(NotchDisplaySkin.resolve(display: "1", fallback: .liquid, stored: stored), .boring)
        XCTAssertEqual(
            NotchDisplaySkin.resolve(display: "1", displayUUID: "uuid-ext", fallback: .liquid, stored: stored),
            .dynamicIsland,
            "UUID match takes precedence over numeric display ID"
        )
        NotchDisplaySkin.set(nil, for: "1", defaults)
        XCTAssertEqual(
            NotchDisplaySkin.resolve(display: "1", fallback: .liquid, stored: NotchDisplaySkin.stored(defaults)),
            .liquid
        )
    }

    func testWeekStripCrossesMonthBoundary() {
        let now = utc.date(from: DateComponents(year: 2026, month: 4, day: 1))!
        let numbers = NotchLayoutSpec.weekStrip(now: now, calendar: utc).map(\.dayNumber)
        XCTAssertEqual(numbers, [29, 30, 31, 1, 2, 3, 4])
    }

    func testClockText() {
        XCTAssertEqual(NotchLayoutSpec.clockText(0), "0:00")
        XCTAssertEqual(NotchLayoutSpec.clockText(65), "1:05")
        XCTAssertEqual(NotchLayoutSpec.clockText(3725), "1:02:05")
        XCTAssertEqual(NotchLayoutSpec.clockText(-4), "0:00")
    }

    // Phase 34 witness: the notch pages must never ship hardcoded demo numbers again.
    func testNotchPagesHaveNoMockLiterals() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for (file, bad) in [("NotchProductivityPageView", ["No conflicts today"]),
                            ("NotchAIPageView", ["Claude 3.7 Sonnet"])] {
            let src = try String(contentsOf: root.appendingPathComponent("App/Scenes/Notch/\(file).swift"), encoding: .utf8)
            for literal in bad { XCTAssertFalse(src.contains(literal), "\(file) still has \(literal)") }
        }
    }

    // Phase 34e: a finished download is its own deduped event kind.
    func testDownloadFinishedDedupeKeyDiffersByName() {
        XCTAssertNotEqual(LiveEvent.downloadFinished(name: "a.zip").dedupeKey, LiveEvent.downloadFinished(name: "b.zip").dedupeKey)
        XCTAssertEqual(LiveEvent.downloadFinished(name: nil).dedupeKey, "download|")
    }

    // Phase 48a: a card that asks for more height than the page body has is clipped by the panel with no
    // warning, so the Productivity page's row budget is asserted against the real body instead of eyeballed.
    func testProductivityCardsFitThePageBody() {
        XCTAssertEqual(NotchLayoutSpec.pageBodyHeight(headerHeight: 38), 132)
        // 38 is the menu bar of this machine's notched display; 44 a taller one; 26 the no-notch fallback.
        for header in [CGFloat(38), 44, NotchLayoutSpec.headerHeight(closedHeight: 20)] {
            for hasReminder in [true, false] {
                XCTAssertTrue(
                    NotchProductivityLayout.fits(headerHeight: header, hasReminder: hasReminder,
                                                 cardPadding: NotchDesignSpec.cardPadding),
                    "header \(header) with a reminder: \(hasReminder)"
                )
            }
        }
        XCTAssertFalse(
            NotchProductivityLayout.fits(headerHeight: 120, hasReminder: true, cardPadding: NotchDesignSpec.cardPadding),
            "the guard has to be able to fail"
        )
    }

    // MARK: - Plan 1.5: compact home reflow

    /// The compact preset's own open width (480) cannot hold the calendar column at native type, so the
    /// home reflows to one card instead of scaling the 640 pt layout to 75 %.
    func testCompactHomeDropsTheCalendarColumnAndFullKeepsIt() {
        XCTAssertFalse(NotchCompactHome.showsCalendar(openWidth: NotchGeometry.classicOpenSize.width))
        XCTAssertTrue(NotchCompactHome.showsCalendar(openWidth: NotchGeometry.openSize.width))
        XCTAssertTrue(NotchCompactHome.showsCalendar(openWidth: 560))
        XCTAssertFalse(NotchCompactHome.showsCalendar(openWidth: 559.9))
    }

    /// Both presets' real windows are covered by the rule, so a future width change cannot silently drop or
    /// keep the calendar column without this test moving.
    func testPresetOpenWidthsAgreeWithTheCompactRule() {
        for skin in LiveIslandSkin.allCases {
            let width = NotchGeometry.openSize(for: skin).width
            let expected = width >= NotchCompactHome.calendarColumnMinimumWidth
            XCTAssertEqual(NotchCompactHome.showsCalendar(openWidth: width), expected, "\(skin.rawValue)")
        }
        XCTAssertEqual(NotchCompactHome.nativeSpacing, 10)
        XCTAssertLessThan(NotchCompactHome.nativeSpacing, NotchLayoutSpec.homeSpacing)
    }

    // MARK: - Plan 1.5b2: compact pages fit their cards by default

    func testCompactPagesNeedAnOverflowPolicyOnlyBelowTheFullWidth() {
        XCTAssertTrue(NotchCompactHome.compactsCards(openWidth: NotchGeometry.classicOpenSize.width))
        XCTAssertFalse(NotchCompactHome.compactsCards(openWidth: NotchGeometry.openSize.width))
        XCTAssertFalse(NotchCompactHome.compactsCards(openWidth: NotchCompactHome.calendarColumnMinimumWidth))
        XCTAssertEqual(NotchCompactHome.defaultOverflow, .fit)
        XCTAssertEqual(NotchCompactHome.CompactCardOverflow.storageKey,
                       "com.katikati.notch.compactCardOverflow")
    }

    /// The default row shares the window: every card width puts the whole row inside the usable width,
    /// for every number of visible shelf widgets, without falling under the readable floor.
    func testFittedCompactRowNeverWiderThanTheWindow() {
        let width = NotchGeometry.classicOpenSize.width
        let usable = NotchCompactHome.usableWidth(openWidth: width)
        XCTAssertEqual(usable, 404)
        for cards in 1...DroppyShelfWidgetKind.allCases.count {
            let card = NotchCompactHome.fitCardWidth(openWidth: width, cards: cards)
            let row = card * CGFloat(cards) + CGFloat(cards - 1) * NotchCompactHome.nativeSpacing
            XCTAssertLessThanOrEqual(row, usable + 0.01, "\(cards) cards")
            XCTAssertGreaterThanOrEqual(card, NotchCompactHome.fitMinimumCardWidth, "\(cards) cards")
        }
        // Three visible widgets: the default shelf is exactly the three-card case.
        XCTAssertEqual(NotchCompactHome.fitCardWidth(openWidth: width, cards: 3), (404 - 20) / 3, accuracy: 0.01)
    }

    func testCompactFitFallsBackWhenCardFloorsExceedAvailableWidth() {
        XCTAssertTrue(NotchCompactHome.canFitCards(openWidth: 480, cards: 4))
        XCTAssertFalse(NotchCompactHome.canFitCards(openWidth: 460, cards: 4))
        XCTAssertTrue(NotchCompactHome.canFitCards(openWidth: 460, cards: 3))
    }

    /// The scrolled row stays an option, and it is still wider than the compact window on purpose.
    func testCompactCardWidthNeverFallsBelowTheNativeMinimum() {
        let compact = NotchCompactHome.cardWidth(openWidth: NotchGeometry.classicOpenSize.width, cards: 3)
        XCTAssertEqual(compact, NotchCompactHome.minimumCardWidth)
        XCTAssertGreaterThan(compact * 3, NotchGeometry.classicOpenSize.width,
                             "three native cards must overflow a compact window into a scroll row")

        let full = NotchCompactHome.cardWidth(openWidth: NotchGeometry.openSize.width, cards: 2)
        XCTAssertGreaterThan(full, compact)
        XCTAssertLessThanOrEqual(full, 320)
        XCTAssertEqual(NotchCompactHome.cardWidth(openWidth: 640, cards: 0),
                       640 - 2 * (NotchDesignSpec.openCornerRadii.topFlaring + NotchDesignSpec.gridPadding.leading))
    }

    func testCompactCalendarWeekFitsBesideTheAgenda() {
        XCTAssertEqual(NotchCompactHome.calendarDateWidth, 162)
        let insets = 2 * (NotchDesignSpec.openCornerRadii.topFlaring + NotchDesignSpec.gridPadding.leading)
        XCTAssertGreaterThanOrEqual(NotchGeometry.classicOpenSize.width - insets
                                    - NotchDesignSpec.cardSpacing - NotchCompactHome.calendarDateWidth,
                                    NotchCompactHome.minimumCardWidth)
    }

    func testCompactCardWidthIsClampedAtBothEnds() {
        XCTAssertEqual(NotchCompactHome.cardWidth(openWidth: 100, cards: 4), NotchCompactHome.minimumCardWidth)
        XCTAssertEqual(NotchCompactHome.cardWidth(openWidth: 2000, cards: 1), 320)
    }

    // MARK: - NP-R2: dashboard fit and header page icons

    func testDashboardFitAtPresetWidths() {
        let at480 = NotchDashboardFit.resolve(openWidth: 480)
        XCTAssertFalse(at480.showsCalendar)
        XCTAssertTrue(at480.isCompactSingleColumn)
        XCTAssertEqual(at480.bottomTiles, [.weather])

        for width in [CGFloat(640), 660, 820] {
            let layout = NotchDashboardFit.resolve(openWidth: width)
            XCTAssertTrue(layout.showsCalendar, "width \(width)")
            XCTAssertTrue(layout.showsBottomRow, "width \(width)")
            XCTAssertEqual(layout.bottomTiles, [.weather, .battery, .systemStats], "width \(width)")
        }

        let singleRowHeight = NotchDashboardFit.resolve(openWidth: 640, openHeight: 190)
        XCTAssertTrue(singleRowHeight.showsCalendar)
        XCTAssertFalse(singleRowHeight.showsBottomRow)
        XCTAssertTrue(singleRowHeight.bottomTiles.isEmpty)
    }

    func testOpenPagesShareOneFourteenPointSidePadding() {
        XCTAssertEqual(NotchDesignSpec.openSidePadding, 14)
        XCTAssertEqual(NotchPageChrome.availableLeftClusterWidth(
            openWidth: 640, hasHardwareNotch: false, cameraKeepoutWidth: 0,
            closedWidth: 185, horizontalInset: NotchDesignSpec.openSidePadding
        ), 552)
    }

    func testHeaderPageIconsFitByMeasuredWidth() {
        for width in [CGFloat(640), 660, 720, 820] {
            XCTAssertTrue(
                NotchPageChrome.fitsPageIcons(openWidth: width, hasHardwareNotch: true, cameraKeepoutWidth: 160, closedWidth: 185, leftPageCount: 7),
                "notched \(width)"
            )
            XCTAssertTrue(
                NotchPageChrome.fitsPageIcons(openWidth: width, hasHardwareNotch: true, cameraKeepoutWidth: 160, closedWidth: 185, leftPageCount: 8),
                "notched \(width) with teleprompter"
            )
        }
        // Compact notched 480 pt cannot hold 7 icons beside camera keepout, so it falls back to Menu;
        // once reduced to <= 5 icons or on a notchless display, icons fit.
        XCTAssertFalse(NotchPageChrome.fitsPageIcons(openWidth: 480, hasHardwareNotch: true, cameraKeepoutWidth: 160, closedWidth: 185, leftPageCount: 7))
        XCTAssertTrue(NotchPageChrome.fitsPageIcons(openWidth: 480, hasHardwareNotch: true, cameraKeepoutWidth: 160, closedWidth: 185, leftPageCount: 5))
        XCTAssertTrue(NotchPageChrome.fitsPageIcons(openWidth: 480, hasHardwareNotch: false, cameraKeepoutWidth: 0, closedWidth: 185, leftPageCount: 7))
    }
}

extension NotchLayoutSpecTests {
    func testWijetiCapabilitiesRequireLiveCompatiblePeerAndPreserveDockPlacement() throws {
        let widget = WidgetPublication(id: "clock-a", inlineKind: .clock)
        let legacy = WidgetPublication(id: "old")
        let hidden = WidgetPublication(id: "clock-b", hidden: true, inlineKind: .clock)
        var state = WijetiBridgeState(
            peer: BridgePeer(pid: 1, bundleIdentifier: BridgeContract.wijetiBundleID, updatedAt: 0),
            widgets: [widget, legacy, hidden]
        )
        XCTAssertEqual(NotchWidgetPages.wijetiCatalog(state, peerIsRunning: true), ["wijeti.clock-a": .clock])
        XCTAssertTrue(NotchWidgetPages.wijetiCatalog(state, peerIsRunning: false).isEmpty)
        state.schemaVersion += 1
        XCTAssertTrue(NotchWidgetPages.wijetiCatalog(state, peerIsRunning: true).isEmpty)

        var layout = NotchWidgetPages()
        let page = NotchWidgetPages.Page(id: UUID(), name: "Clock", widgets: ["wijeti.clock-a"])
        layout.pages = [page]
        layout.dockID = page.id
        XCTAssertEqual(NotchWidgetPages.decode(try XCTUnwrap(layout.encoded()))?.dock, page)
    }

    func testWidgetDragReordersWithinPageAndRejectsUnknownIDs() {
        var layout = NotchWidgetPages()
        let id = UUID()
        layout.pages = [.init(id: id, name: "Daily", widgets: ["a", "b", "c"])]
        XCTAssertTrue(layout.moveWidget("a", to: "c", in: id))
        XCTAssertEqual(layout.pages[0].widgets, ["b", "c", "a"])
        XCTAssertTrue(layout.moveWidget("a", to: "b", in: id))
        XCTAssertFalse(layout.moveWidget("a", to: "missing", in: id))
        XCTAssertFalse(layout.moveWidget("a", to: "b", in: UUID()))
        XCTAssertEqual(layout.pages[0].widgets, ["a", "b", "c"])
    }

    func testWidgetPagesRoundTripAndRestoreWithoutDeletingThePage() throws {
        var layout = NotchWidgetPages()
        let widgets = [NotchWidgetPages.id(for: .nowPlaying), "wijeti.future"]
        let page = NotchWidgetPages.Page(id: UUID(), name: "Daily", widgets: widgets)
        layout.pages = [page]
        layout.homeID = page.id

        let saved = try XCTUnwrap(layout.encoded())
        XCTAssertEqual(NotchWidgetPages.decode(saved)?.home, page)
        XCTAssertEqual(NotchWidgetPages.kind(for: widgets[0]), .nowPlaying)
        XCTAssertNil(NotchWidgetPages.kind(for: widgets[1]))

        layout.homeID = nil
        XCTAssertEqual(NotchWidgetPages.decode(try XCTUnwrap(layout.encoded()))?.pages, [page])
        XCTAssertNil(layout.home)

        layout.homeID = page.id
        layout.removePage(page.id)
        XCTAssertNil(layout.homeID)
        XCTAssertTrue(layout.pages.isEmpty)
    }

    func testWidgetPageCodecRejectsUnsupportedVersionsAndDuplicateWidgets() {
        let invalid = #"{ "version": 2, "pages": [] }"#
        XCTAssertNil(NotchWidgetPages.decode(invalid))

        var layout = NotchWidgetPages()
        let widget = NotchWidgetPages.id(for: .weather)
        layout.pages = [.init(id: UUID(), name: "Daily", widgets: [widget, widget])]
        XCTAssertNil(layout.encoded())
    }
    func testDockAssignmentIsIndependentAndRejectsNotchOnlyWidgets() throws {
        var layout = NotchWidgetPages()
        let home = NotchWidgetPages.Page(id: UUID(), name: "Home", widgets: [NotchWidgetPages.id(for: .mirror)])
        let dock = NotchWidgetPages.Page(id: UUID(), name: "Dock", widgets: [NotchWidgetPages.id(for: .calendar)])
        XCTAssertFalse(NotchWidgetPages.canUseInDock(home))
        XCTAssertTrue(NotchWidgetPages.canUseInDock(dock))
        layout.pages = [home, dock]
        layout.homeID = home.id
        layout.dockID = dock.id

        var saved = try XCTUnwrap(NotchWidgetPages.decode(try XCTUnwrap(layout.encoded())))
        saved.removePage(home.id)
        XCTAssertNil(saved.home)
        XCTAssertEqual(saved.dock, dock)
    }

}

extension NotchLayoutSpecTests {
    func testWidgetPageOrderingAndHidingPreserveAssignments() throws {
        let widget = NotchWidgetPages.id(for: .weather)
        let first = NotchWidgetPages.Page(id: UUID(), name: "First", widgets: [widget])
        let second = NotchWidgetPages.Page(id: UUID(), name: "Second", widgets: [widget])
        var pages = NotchWidgetPages()
        pages.pages = [first, second]
        pages.homeID = first.id
        pages.dockID = first.id
        pages.movePage(first.id, by: 1)
        pages.hiddenIDs.insert(first.id)

        var restored = try XCTUnwrap(NotchWidgetPages.decode(try XCTUnwrap(pages.encoded())))
        XCTAssertEqual(restored.pages, [second, first])
        XCTAssertEqual(restored.visiblePages, [second])
        XCTAssertNil(restored.home)
        XCTAssertNil(restored.dock)
        restored.hiddenIDs.remove(first.id)
        XCTAssertEqual(restored.home, first)
        XCTAssertEqual(restored.dock, first)
    }

    func testContextProfilesMatchAppFocusAndDisplayRole() {
        let customID = UUID()
        let profiles = [
            NotchContextProfile(id: "focus", name: "Focus Deck", requiresFocusRunning: true, page: .studioHub, widgetPageID: customID),
            NotchContextProfile(id: "lg", name: "External", isBuiltinDisplay: false, page: .home, widgetPageID: customID),
            NotchContextProfile(id: "code", name: "Code", bundleIDs: ["com.apple.dt.Xcode"], page: .aiTracker),
        ]

        let focusRes = NotchPagingPolicy.resolveContext(
            aiTurnActive: false, frontmostBundleID: "com.apple.dt.Xcode",
            focusRunning: true, isBuiltinDisplay: true, profiles: profiles
        )
        XCTAssertEqual(focusRes.page, .studioHub)
        XCTAssertEqual(focusRes.widgetPageID, customID)

        let codeRes = NotchPagingPolicy.resolveContext(
            aiTurnActive: false, frontmostBundleID: "com.apple.dt.Xcode",
            focusRunning: false, isBuiltinDisplay: true, profiles: profiles
        )
        XCTAssertEqual(codeRes.page, .aiTracker)
        XCTAssertNil(codeRes.widgetPageID)

        let extRes = NotchPagingPolicy.resolveContext(
            aiTurnActive: false, frontmostBundleID: nil,
            focusRunning: false, isBuiltinDisplay: false, profiles: profiles
        )
        XCTAssertEqual(extRes.widgetPageID, customID)
    }

    func testStableNotchPageIDAndRosterMigration() throws {
        let customUUID = UUID()
        let builtinID = NotchPageID.builtin(.aiTracker)
        let customID = NotchPageID.custom(customUUID)
        XCTAssertEqual(NotchPageID(stableString: builtinID.stableString), builtinID)
        XCTAssertEqual(NotchPageID(stableString: customID.stableString), customID)
        XCTAssertEqual(NotchPageID(stableString: "\(NotchPage.shelf.rawValue)"), .builtin(.shelf))

        var custom = NotchWidgetPages()
        custom.pages = [NotchWidgetPages.Page(id: customUUID, name: "Dev", widgets: [NotchWidgetPages.id(for: .devServers)])]
        let roster = NotchPageRoster.migrated(from: NotchPageLayout(), customPages: custom)
        let visible = roster.visible(availableBuiltins: [.home, .aiTracker], customPages: custom)
        XCTAssertTrue(visible.contains(.builtin(.home)))
        XCTAssertTrue(visible.contains(.custom(customUUID)))
    }

    func testMultiTimerCapPauseResumeAndNextFireDate() throws {
        var timers = MultiTimerStoreModel()
        let t0 = Date(timeIntervalSince1970: 2_000)
        let s1 = try XCTUnwrap(timers.start(label: "Tea", duration: 180, now: t0))
        _ = try XCTUnwrap(timers.start(label: "Build", duration: 60, now: t0))
        _ = try XCTUnwrap(timers.start(label: "Stretch", duration: 300, now: t0))
        _ = try XCTUnwrap(timers.start(label: "Pasta", duration: 600, now: t0))
        XCTAssertNil(timers.start(label: "Fifth", duration: 10, now: t0))
        XCTAssertEqual(timers.nextFireDate(after: t0), t0.addingTimeInterval(60))

        timers.pause(id: s1.id, now: t0.addingTimeInterval(30))
        XCTAssertFalse(timers.slots[0].isRunning)
        XCTAssertEqual(timers.slots[0].remaining(at: t0.addingTimeInterval(100)), 150, accuracy: 0.001)
        timers.resume(id: s1.id, now: t0.addingTimeInterval(100))
        XCTAssertEqual(timers.slots[0].endDate, t0.addingTimeInterval(250))
    }

    func testDevServerScannerParsesListeningDevPortsOnly() {
        let sample = """
        COMMAND   PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
        node    12345 user   22u  IPv6 0x1234      0t0  TCP *:3000 (LISTEN)
        python3 23456 user   10u  IPv4 0x2345      0t0  TCP 127.0.0.1:8000 (LISTEN)
        ControlC  500 user   11u  IPv4 0x3456      0t0  TCP *:7000 (LISTEN)
        node    12345 user   23u  IPv4 0x4567      0t0  TCP 127.0.0.1:3000 (LISTEN)
        """
        let parsed = DevServerScanner.parseLsof(sample)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed.map(\.port), [3000, 8000])
        XCTAssertEqual(parsed.map(\.command), ["node", "python3"])
    }

    func testPresenterHandoffStackTakeoverAndDockBack() {
        var stack = PresenterHandoffStack()
        let notch = UUID()
        let floating = UUID()
        stack.present(notch)
        XCTAssertEqual(stack.activePresenter, notch)
        stack.present(floating, takeOver: true)
        XCTAssertEqual(stack.activePresenter, floating)
        XCTAssertEqual(stack.dismiss(floating), notch)
        XCTAssertNil(stack.dismiss(notch))
        XCTAssertTrue(stack.isEmpty)
    }

    func testHardwareCutoutWidthReservesFullBezelNotJustInnerCameraBox() {
        let m = NotchGeometry.metrics(
            screenWidth: 1710, safeAreaTop: 37.5, auxLeftWidth: 751, auxRightWidth: 751, menuBarHeight: 38
        )
        XCTAssertEqual(m.hardwareCutoutWidth, 212)
        let wg = NotchWingGeometry.capsule(width: 340, metrics: m)
        XCTAssertEqual(wg.centerGapWidth, 212)
        XCTAssertEqual(wg.wingBudget, 56, accuracy: 0.01)
        let usable640 = 640 - 2 * (NotchDesignSpec.openCornerRadii.topFlaring + NotchDesignSpec.gridPadding.leading)
        let resolvedTab = NotchPageChrome.resolvedTabWidth(
            openWidth: 640, hasHardwareNotch: true, cameraKeepoutWidth: m.hardwareCutoutWidth,
            closedWidth: m.closedSize.width, leftPageCount: 7
        )
        XCTAssertNotNil(resolvedTab)
        let tabsW = NotchPageChrome.pageIconsWidth(leftCount: 7, tabWidth: resolvedTab ?? 26)
        XCTAssertLessThanOrEqual(tabsW, (usable640 - m.hardwareCutoutWidth) / 2,
                                 "Left header tabs must stay clear of the 212 pt physical Mac notch")
    }
}
