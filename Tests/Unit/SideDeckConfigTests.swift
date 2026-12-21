import XCTest
@testable import KatiKati

final class SideDeckConfigTests: XCTestCase {
    func testSizePresetsRoundTripAndCycle() throws {
        let suite = "SideDeckConfigTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(SideDeckConfig.stored(in: defaults).sizePreset, .standard)
        let presets = SideDeckConfig.SizePreset.allCases
        for (index, preset) in presets.enumerated() {
            SideDeckConfig(width: 470, sizePreset: preset).write(to: defaults)
            XCTAssertEqual(SideDeckConfig.stored(in: defaults).sizePreset, preset)
            XCTAssertEqual(SideDeckConfig.stored(in: defaults).width, 470)
            XCTAssertEqual(preset.next, presets[(index + 1) % presets.count])
        }
    }

    func testSmartHomePageIsNamedForTheSurfaceItShows() {
        XCTAssertEqual(SideDeckTab.home.title, "Smart Home")
        XCTAssertEqual(SideDeckTab.home.symbol, "lightbulb.fill", "the notch's smart home page wears the same glyph")
        XCTAssertEqual(SideDeckTab(rawValue: "home"), .home, "the stored raw value must not move")
        XCTAssertEqual(SideDeckTab.home.searchPlaceholder, "Search devices")
    }

    func testPresetResizeClearsVisibleDocksAndAutoHideLane() {
        let display = CGRect(x: 0, y: 0, width: 1150, height: 900)
        let docks: [SideDeckConfig.DockObstacle] = [
            .init(edge: .left, frame: CGRect(x: 0, y: 0, width: 120, height: 900), magnificationPad: 16),
            .init(edge: .bottom, frame: CGRect(x: 0, y: 0, width: 1150, height: 60)),
            .init(edge: .right, frame: .zero, autoHide: true)
        ]
        let frames = SideDeckConfig.SizePreset.allCases.map { preset in
            SideDeckConfig(identityStrip: true, sizePreset: preset).panelFrame(in: display, dockObstacles: docks)
        }
        XCTAssertEqual(frames[0].width, 360)
        XCTAssertEqual(frames[1].width, 400)
        XCTAssertGreaterThan(frames[2].width, frames[1].width)
        XCTAssertGreaterThan(frames[3].width, frames[2].width)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: frames[2].width, identityStrip: true), 2)
        for frame in frames {
            XCTAssertGreaterThanOrEqual(frame.minX, 150)
            XCTAssertLessThanOrEqual(frame.maxX, 1144)
            XCTAssertGreaterThanOrEqual(frame.minY, 74)
        }
        let narrow = CGRect(x: 0, y: 0, width: 320, height: 900)
        for preset in SideDeckConfig.SizePreset.allCases {
            let frame = SideDeckConfig(sizePreset: preset).panelFrame(in: narrow, dockObstacles: docks)
            XCTAssertGreaterThanOrEqual(frame.minX, 150)
            XCTAssertLessThanOrEqual(frame.maxX, 314)
        }
    }

    func testColumnBreakpointsAccountForIdentityStrip() {
        let twoColumns = SideDeckConfig.twoColumnMinimum + SideDeckMetrics.chromeWidth
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: twoColumns), 2)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: twoColumns, identityStrip: true), 1)
        XCTAssertEqual(SideDeckConfig.columns(
            forPanelWidth: twoColumns + SideDeckMetrics.identityStripChromeWidth, identityStrip: true
        ), 2)
    }

    func testDefaultsMatchTheDeckAsItShips() {
        let config = SideDeckConfig.standard
        XCTAssertEqual(config.side, .left)
        XCTAssertEqual(config.width, 400)
        XCTAssertFalse(config.edgeActivation, "edge activation stays opt-in")
        XCTAssertEqual(config.dwell, 0.18, accuracy: 0.0001)
        XCTAssertFalse(config.identityStrip, "the identity strip is off by default")
        XCTAssertFalse(config.mergedWeatherHandle)
    }

    func testValuesClampToTheSupportedRanges() {
        XCTAssertEqual(SideDeckConfig(width: 100).width, 360)
        XCTAssertEqual(SideDeckConfig(width: 900).width, 560)
        XCTAssertEqual(SideDeckConfig(dwell: 0).dwell, 0.08, accuracy: 0.0001)
        XCTAssertEqual(SideDeckConfig(dwell: 5).dwell, 0.6, accuracy: 0.0001)
    }

    func testPanelSitsBelowTheMenuBarAndAboveTheDockOnEitherSide() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let left = SideDeckConfig(side: .left).panelFrame(in: visible)
        XCTAssertEqual(left.minX, 8)
        XCTAssertEqual(left.minY, SideDeckConfig.bottomInset)
        XCTAssertEqual(left.height, visible.height - SideDeckConfig.topInset - SideDeckConfig.bottomInset)
        XCTAssertEqual(left.maxY, visible.maxY - SideDeckConfig.topInset, "the panel starts below the menu bar")

        let right = SideDeckConfig(side: .right).panelFrame(in: visible)
        XCTAssertEqual(right.maxX, visible.maxX - 8)
        XCTAssertEqual(right.width, 400)
        XCTAssertEqual(SideDeckConfig(side: .left).side.toggled, .right)
    }

    func testNarrowDisplayNeverLetsThePanelEscape() {
        let visible = CGRect(x: 0, y: 0, width: 600, height: 400)
        let frame = SideDeckConfig(width: 560).panelFrame(in: visible)
        XCTAssertGreaterThanOrEqual(frame.minX, visible.minX)
        XCTAssertLessThanOrEqual(frame.maxX, visible.maxX)
    }

    func testBentoColumnsFollowTheContentWidthBreakpoints() {
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 1_200), 3)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 900), 3)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 899), 2)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 620), 2)
        XCTAssertEqual(SideDeckConfig.columns(forContentWidth: 619), 1)
    }

    func testReduceMotionDropsTheScaleButNotTheFade() {
        XCTAssertEqual(SideDeckConfig.entryScale(reduceMotion: false), 0.98)
        XCTAssertEqual(SideDeckConfig.entryScale(reduceMotion: true), 1)
    }

    // MARK: - RS-1: motion and metrics

    /// Entry and exit run along the same path: toward the edge the deck is docked to, never out of its centre.
    func testEntryTravelFollowsTheDockedEdge() {
        XCTAssertEqual(SideDeckConfig(side: .left).entryOffset(), -SideDeckMotion.standard.edgeTravel)
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset(), SideDeckMotion.standard.edgeTravel)
        XCTAssertEqual(SideDeckConfig(side: .left).entryOffset().sign, .minus)
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset().sign, .plus)
    }

    func testReduceMotionDropsTheTravelAndTheScaleButKeepsTheFade() {
        XCTAssertEqual(SideDeckConfig(side: .right).entryOffset(reduceMotion: true), 0)
        XCTAssertEqual(SideDeckMotion.standard.travel(reduceMotion: true), 0)
        XCTAssertEqual(SideDeckMotion.standard.scale(reduceMotion: true), 1)
        XCTAssertEqual(SideDeckMotion.standard.scale(reduceMotion: false), 0.98)
    }

    /// Every spring is a response plus a damping ratio, so both must stay in the range where they mean what
    /// the design says: no zero-response springs, no negative or over-unity damping.
    func testMotionValuesStayInTheSanityRange() {
        let motion = SideDeckMotion.standard
        for response in [motion.deckResponse, motion.morphResponse, motion.pressResponse,
                         motion.releaseResponse, motion.selectionResponse] {
            XCTAssertGreaterThan(response, 0)
            XCTAssertLessThanOrEqual(response, 1)
        }
        for damping in [motion.deckDamping, motion.morphDamping, motion.pressDamping,
                        motion.releaseDamping, motion.selectionDamping] {
            XCTAssertGreaterThan(damping, 0)
            XCTAssertLessThanOrEqual(damping, 1)
        }
        XCTAssertGreaterThan(motion.pressScale, 0.9)
        XCTAssertLessThan(motion.pressScale, 1)
        XCTAssertGreaterThan(motion.settleDelay, motion.deckResponse,
                             "the order-out must outlive the exit spring it is waiting for")
    }

    /// SV-9: the wide deck is the named, three-column deck. Expanded has to be wide enough for a 150 pt named
    /// rail *and* 900 pt of content, or it is only a stretched Standard: one column at twice the width.
    func testExpandedIsWideEnoughForANamedRailAndThreeColumns() {
        XCTAssertFalse(SideDeckRailLayout.showsLabels(panelWidth: 400), "Standard stays a glyph rail")
        XCTAssertFalse(SideDeckRailLayout.showsLabels(panelWidth: SideDeckRailLayout.labeledMinimumPanelWidth - 1))
        XCTAssertTrue(SideDeckRailLayout.showsLabels(panelWidth: SideDeckRailLayout.labeledMinimumPanelWidth))

        let wideMinimum = SideDeckConfig.threeColumnMinimum + SideDeckMetrics.chromeWidth(labeledRail: true)
        let screen = CGRect(x: 0, y: 0, width: 1_710, height: 1_112)
        let expanded = SideDeckConfig(sizePreset: .expanded).panelFrame(in: screen)
        XCTAssertTrue(SideDeckRailLayout.showsLabels(panelWidth: expanded.width),
                      "Expanded always names its rail: \(expanded.width) pt")
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: expanded.width, labeledRail: true), 3,
                       "Expanded leaves three columns of content, not two stretched ones")
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: wideMinimum - 1, labeledRail: true), 2,
                       "one point under the floor is a two-column bento again")

        let narrow = CGRect(x: 0, y: 0, width: 1_200, height: 800)
        let compact = SideDeckConfig(sizePreset: .compact).panelFrame(in: narrow)
        XCTAssertFalse(SideDeckRailLayout.showsLabels(panelWidth: compact.width))
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: compact.width, labeledRail: false), 1)
    }

    /// SV-10: a flat forecast is a real forecast. The curve keeps its sampled x positions and sits on the
    /// baseline instead of vanishing into the card's own hairline; a rising reading still reaches the top.
    func testWeatherCurveHoldsItsGeometryForAFlatForecast() {
        let size = CGSize(width: 120, height: 16)
        let flat = SideDeckWeatherCurveGeometry.points(in: size, temperatures: [5, 5, 5, 5])
        XCTAssertEqual(flat.count, 4)
        XCTAssertEqual(flat.map(\.x), [15, 45, 75, 105], "samples stay centred in their slots")
        XCTAssertTrue(flat.allSatisfy { $0.y == size.height }, "a flat reading sits on the baseline, one line")

        let rising = SideDeckWeatherCurveGeometry.points(in: size, temperatures: [0, 10])
        XCTAssertEqual(rising.first?.y, size.height)
        XCTAssertEqual(rising.last?.y, 0)
        XCTAssertTrue(SideDeckWeatherCurveGeometry.points(in: size, temperatures: []).isEmpty)
    }

    /// The labelled rail's chrome is the same arithmetic as the glyph rail's, one rail width wider — the grids
    /// subtract it instead of the 60 pt one, so nothing is drawn under the named column.
    func testLabeledRailChromeIsTheSameArithmetic() {
        XCTAssertEqual(SideDeckMetrics.chromeWidth(labeledRail: false), SideDeckMetrics.chromeWidth)
        XCTAssertEqual(SideDeckMetrics.chromeWidth(labeledRail: true),
                       SideDeckMetrics.railWidthLabeled + SideDeckMetrics.railGap + SideDeckMetrics.panelPadding * 2)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: SideDeckConfig.threeColumnMinimum
                                                + SideDeckMetrics.chromeWidth(labeledRail: true), labeledRail: true), 3)
    }

    /// The view now derives its columns from the panel width; the breakpoints must be the ones SD-1 shipped.
    func testColumnsFromPanelWidthMatchTheContentBreakpoints() {
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 1_100), 3)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 620 + SideDeckMetrics.chromeWidth), 2)
        XCTAssertEqual(SideDeckConfig.columns(forPanelWidth: 600), 1)
        XCTAssertEqual(SideDeckMetrics.railWidth + SideDeckMetrics.railGap + SideDeckMetrics.panelPadding * 2,
                       SideDeckMetrics.chromeWidth)
    }

    // MARK: - RS-5: the morph

    /// The deck starts as the handle's ink and ends as exactly the panel it was before the morph existed.
    func testMorphStartsAsTheHandleAndEndsAsThePanel() {
        XCTAssertEqual(SideDeckMorph.width(progress: 0, panelWidth: 400), SideDeckMorph.nubWidth)
        XCTAssertEqual(SideDeckMorph.height(progress: 0, panelHeight: 860), SideDeckMorph.nubHeight)
        XCTAssertEqual(SideDeckMorph.width(progress: 1, panelWidth: 400), 400, accuracy: 0.001)
        XCTAssertEqual(SideDeckMorph.height(progress: 1, panelHeight: 860), 860, accuracy: 0.001)
        XCTAssertEqual(SideDeckMorph.cornerRadius(progress: 1, panelWidth: 400, panelHeight: 860, expanded: 26),
                       26, accuracy: 0.001, "full growth is the shell's own radius")
    }

    /// The nub is a capsule by construction: half its short side, not a second tuned value.
    func testTheNubIsACapsule() {
        XCTAssertEqual(SideDeckMorph.cornerRadius(progress: 0, panelWidth: 400, panelHeight: 860, expanded: 26),
                       SideDeckMorph.nubWidth / 2)
    }

    /// Width leads height — the deck gains body before it unfurls — and neither dimension ever leaves the
    /// range between the nub and the panel, including for a spring that overshoots or reverses.
    func testMorphGrowthIsMonotonicAndBounded() {
        var lastWidth: CGFloat = 0
        var lastHeight: CGFloat = 0
        for step in stride(from: 0.0, through: 1.0, by: 0.05) {
            let p = CGFloat(step)
            let w = SideDeckMorph.width(progress: p, panelWidth: 400)
            let h = SideDeckMorph.height(progress: p, panelHeight: 860)
            XCTAssertGreaterThanOrEqual(w, lastWidth)
            XCTAssertGreaterThanOrEqual(h, lastHeight)
            lastWidth = w
            lastHeight = h
            let opacity = SideDeckMorph.contentOpacity(progress: p)
            XCTAssertTrue(opacity >= 0 && opacity <= 1, "content opacity is a real opacity")
        }
        let halfway = SideDeckMorph.width(progress: 0.5, panelWidth: 400) / 400
        XCTAssertGreaterThan(halfway, 0.5, "width leads the unfurl")

        XCTAssertEqual(SideDeckMorph.width(progress: 1.2, panelWidth: 400), 400, accuracy: 0.001)
        XCTAssertEqual(SideDeckMorph.width(progress: -0.2, panelWidth: 400), SideDeckMorph.nubWidth)
        XCTAssertEqual(SideDeckMorph.height(progress: 4, panelHeight: 860), 860, accuracy: 0.001)
    }

    /// Content is held back until the shell has room, and is fully there at full growth.
    func testContentIsHeldBackUntilTheShellHasRoom() {
        XCTAssertEqual(SideDeckMorph.contentOpacity(progress: 0), 0)
        XCTAssertEqual(SideDeckMorph.contentOpacity(progress: SideDeckMorph.revealStart), 0, accuracy: 0.0001)
        XCTAssertEqual(SideDeckMorph.contentOpacity(progress: 1), 1, accuracy: 0.0001)
        XCTAssertLessThan(SideDeckMorph.contentOpacity(progress: 0.5), 1)
    }

    /// Reduce Motion shows the finished panel from the first frame; the deck arrives on opacity alone.
    func testReduceMotionKeepsTheFinishedPanel() {
        XCTAssertEqual(SideDeckMorph.progress(reduceMotion: true, presented: false), 1)
        XCTAssertEqual(SideDeckMorph.progress(reduceMotion: true, presented: true), 1)
        XCTAssertEqual(SideDeckMorph.progress(reduceMotion: false, presented: false), 0)
        XCTAssertEqual(SideDeckMorph.progress(reduceMotion: false, presented: true), 1)
    }

    // MARK: - RS-6: the rail's hierarchy and its scroll rule

    /// The rail keeps the destinations it has always drawn, in the runs the redesign gives them — so “grouped”
    /// never quietly means “fewer”.
    func testTheRailKeepsItsEighteenDestinationsInThreeGroups() {
        let reach = SideDeckRailLayout.tabs(in: .reach)
        let pages = SideDeckRailLayout.tabs(in: .pages)
        let tools = SideDeckRailLayout.tabs(in: .tools)
        XCTAssertEqual(reach, [.windows], "Windows is the one page in the reach run")
        XCTAssertEqual(pages.count, 10, "Translation has its own rail page")
        XCTAssertEqual(tools.count, 5)
        XCTAssertEqual(SideDeckRailLayout.itemCount(in: .reach), 3, "Search and Apps are commands, not pages")
        XCTAssertEqual(SideDeckRailLayout.groupedItemCount, 18, "the rail contains the independent Translation page")

        let all = reach + pages + tools
        XCTAssertEqual(Set(all).count, all.count, "no destination is drawn twice")
        XCTAssertTrue(pages.contains(.translation))
        XCTAssertFalse(all.contains(.markets), "Markets opens from the dashboard, not the rail")
        XCTAssertEqual(Set(all).union([.markets]).count, SideDeckTab.allCases.count,
                       "every page the deck owns stays reachable from the rail or the dashboard")
    }

    /// The worst case the app permits: a minimum-height deck. Seventeen destinations cannot fit it, so the rail
    /// proves it scrolls instead of clipping — the run keeps at least one whole button and the foot keeps the
    /// rest of the column.
    func testTheRailScrollsInsteadOfClippingAtTheMinimumPanelHeight() {
        let railHeight = SideDeckRailLayout.railHeight(forPanelHeight: SideDeckMetrics.minimumPanelHeight)
        let fit = SideDeckRailLayout.fit(availableHeight: railHeight)
        XCTAssertTrue(fit.needsScroll, "seventeen destinations do not fit a minimum-height deck")
        XCTAssertFalse(fit.clips, "the run must never be smaller than one button")
        XCTAssertGreaterThanOrEqual(fit.viewport, SideDeckRailLayout.itemHeight)
        XCTAssertEqual(fit.viewport + SideDeckRailLayout.padding * 2 + SideDeckRailLayout.pinnedHeight,
                       railHeight, accuracy: 0.001, "the column is exactly the height it was given")
        XCTAssertLessThan(fit.viewport, SideDeckRailLayout.groupedHeight, "the run really is the part that scrolls")
    }

    /// Swept across every height from the minimum deck up: the scroll decision tracks the content, and the
    /// viewport never drops below one button, so no destination is ever unreachable.
    func testNoPermittedRailHeightClipsADestination() {
        let floor = SideDeckRailLayout.railHeight(forPanelHeight: SideDeckMetrics.minimumPanelHeight)
        var height = floor
        while height <= 1_400 {
            let fit = SideDeckRailLayout.fit(availableHeight: height)
            XCTAssertFalse(fit.clips, "clipped at \(height) pt")
            XCTAssertEqual(fit.needsScroll, SideDeckRailLayout.naturalHeight > height,
                           "the threshold is the content itself, at \(height) pt")
            height += 7
        }
    }

    func testTheRailDoesNotScrollWhenItHasRoom() {
        let exact = SideDeckRailLayout.fit(availableHeight: SideDeckRailLayout.naturalHeight)
        XCTAssertFalse(exact.needsScroll)
        XCTAssertEqual(exact.viewport, SideDeckRailLayout.groupedHeight, accuracy: 0.001)
        XCTAssertFalse(SideDeckRailLayout.fit(availableHeight: SideDeckRailLayout.naturalHeight + 40).needsScroll)
    }

    /// The model describes the column the view draws: three runs, two hairlines, one spacing between every pair
    /// of siblings.
    func testTheModelledRailHeightMatchesTheColumnItDescribes() {
        XCTAssertEqual(SideDeckRailLayout.runHeight(itemCount: 3),
                       3 * SideDeckRailLayout.itemHeight + 2 * SideDeckRailLayout.itemSpacing)
        XCTAssertEqual(SideDeckRailLayout.runHeight(itemCount: 0), 0)
        XCTAssertEqual(SideDeckRailLayout.groupedHeight,
                       SideDeckRailLayout.runHeight(itemCount: 3) + SideDeckRailLayout.runHeight(itemCount: 10)
                       + SideDeckRailLayout.runHeight(itemCount: 5)
                       + 2 * (SideDeckRailLayout.hairlineHeight + 2 * SideDeckRailLayout.groupSpacing),
                       accuracy: 0.001)
        XCTAssertEqual(SideDeckRailLayout.naturalHeight,
                       SideDeckRailLayout.groupedHeight + SideDeckRailLayout.padding * 2
                       + SideDeckRailLayout.pinnedHeight,
                       accuracy: 0.001)
        XCTAssertEqual(SideDeckRailLayout.footHeight, SideDeckRailLayout.runHeight(itemCount: 2))
    }

    /// The floor the rail is proved at is a frame the deck actually draws: it stops shrinking at the minimum
    /// panel height, and still never leaves the display it hangs on.
    func testTheDeckStopsShrinkingAtTheMinimumPanelHeight() {
        let short = CGRect(x: 0, y: 0, width: 1_512, height: 380)
        let frame = SideDeckConfig(side: .left).panelFrame(in: short)
        XCTAssertGreaterThanOrEqual(frame.height, SideDeckMetrics.minimumPanelHeight)
        XCTAssertLessThanOrEqual(frame.maxY, short.maxY)
        XCTAssertLessThanOrEqual(frame.maxX, short.maxX)

        // A display shorter than the floor gets the whole display, never a frame outside it.
        let tiny = CGRect(x: 0, y: 0, width: 800, height: 200)
        let tinyFrame = SideDeckConfig(side: .right).panelFrame(in: tiny)
        XCTAssertLessThanOrEqual(tinyFrame.height, tiny.height)
        XCTAssertGreaterThanOrEqual(tinyFrame.minY, tiny.minY)
        XCTAssertGreaterThanOrEqual(tinyFrame.minX, tiny.minX)
    }

    func testLegacyEdgeHoverMigratesOnceBehindAStamp() {
        let suite = "SideDeckConfigMigrationTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "com.katikati.drawer.edgeHover")

        let migrated = SideDeckConfig.migrating(from: defaults)
        XCTAssertTrue(migrated.edgeActivation)
        XCTAssertTrue(defaults.bool(forKey: SideDeckConfig.migrationKey))

        // Stamped: a choice made after the migration is never overwritten by the legacy key.
        defaults.set(false, forKey: SideDeckConfig.defaultsKey + ".edgeActivation")
        XCTAssertFalse(SideDeckConfig.migrating(from: defaults).edgeActivation)
    }

    func testRoundTripThroughDefaults() {
        let suite = "SideDeckConfigRoundTripTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let config = SideDeckConfig(side: .right, width: 480, edgeActivation: true, dwell: 0.3,
                                    identityStrip: true, mergedWeatherHandle: true,
                                    defaultTab: .weather, verticalDockCollision: .centered,
                                    pinnedDisplayUUID: "DISPLAY-UUID-1")
        config.write(to: defaults)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults), config)
    }

    // MARK: - Release 1: Dock clearance & display selection

    func testBottomDockLeaves12To16PtGapIncludingMagnification() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let dock = SideDeckConfig.DockObstacle(
            edge: .bottom,
            frame: CGRect(x: 300, y: 0, width: 900, height: 72),
            magnificationPad: 12,
            autoHide: false
        )
        let frame = SideDeckConfig(side: .left).panelFrame(in: visible, screenFrame: screen, dockObstacles: [dock])
        let gapAboveMagnification = frame.minY - (dock.frame.maxY + dock.magnificationPad)
        XCTAssertGreaterThanOrEqual(gapAboveMagnification, 12)
        XCTAssertLessThanOrEqual(gapAboveMagnification, 16)
    }

    func testAutoHideDockPreservesClearRevealLaneOnAllThreeEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let bottomHidden = SideDeckConfig.DockObstacle(edge: .bottom, frame: .zero, autoHide: true)
        let bottomFrame = SideDeckConfig(side: .left).panelFrame(in: screen, screenFrame: screen, dockObstacles: [bottomHidden])
        XCTAssertGreaterThanOrEqual(bottomFrame.minY, screen.minY + SideDeckConfig.autoHideRevealLane)

        let leftHidden = SideDeckConfig.DockObstacle(edge: .left, frame: .zero, autoHide: true)
        let leftFrame = SideDeckConfig(side: .left).panelFrame(in: screen, screenFrame: screen, dockObstacles: [leftHidden])
        XCTAssertGreaterThanOrEqual(leftFrame.minX, screen.minX + SideDeckConfig.autoHideRevealLane)

        let rightHidden = SideDeckConfig.DockObstacle(edge: .right, frame: .zero, autoHide: true)
        let rightFrame = SideDeckConfig(side: .right).panelFrame(in: screen, screenFrame: screen, dockObstacles: [rightHidden])
        XCTAssertLessThanOrEqual(rightFrame.maxX, screen.maxX - SideDeckConfig.autoHideRevealLane)
    }

    func testVerticalDockCollisionPresetsResolveSameEdgeCollisions() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 950)
        let leftDock = SideDeckConfig.DockObstacle(
            edge: .left,
            frame: CGRect(x: 0, y: 0, width: 68, height: 950),
            magnificationPad: 10,
            autoHide: false
        )

        let inward = SideDeckConfig(side: .left, width: 400, verticalDockCollision: .inward)
            .panelFrame(in: screen, screenFrame: screen, dockObstacles: [leftDock])
        XCTAssertGreaterThanOrEqual(inward.minX, leftDock.frame.maxX + leftDock.magnificationPad + 12)

        let opposite = SideDeckConfig(side: .left, width: 400, verticalDockCollision: .oppositeEdge)
            .panelFrame(in: screen, screenFrame: screen, dockObstacles: [leftDock])
        XCTAssertEqual(opposite.maxX, screen.maxX - 8)

        let centered = SideDeckConfig(side: .left, width: 400, verticalDockCollision: .centered)
            .panelFrame(in: screen, screenFrame: screen, dockObstacles: [leftDock])
        XCTAssertGreaterThan(centered.minX, 300)
        XCTAssertLessThan(centered.maxX, screen.maxX - 300)
    }

    func testPinnedDisplayFallsBackToPrimaryAndSnapsBackOnReconnect() {
        let pinned = "EXT-4K-UUID"
        // Connected: pinned wins over focused/cursor.
        XCTAssertEqual(
            SideDeckConfig.resolveScreenIndex(
                pinnedUUID: pinned,
                focusedWindowDisplayUUID: "BUILT-IN",
                cursorDisplayUUID: "BUILT-IN",
                screenUUIDs: ["BUILT-IN", pinned]
            ),
            1
        )
        // Disconnected: falls back to primary (index 0).
        XCTAssertEqual(
            SideDeckConfig.resolveScreenIndex(
                pinnedUUID: pinned,
                focusedWindowDisplayUUID: "OTHER",
                cursorDisplayUUID: "OTHER",
                screenUUIDs: ["BUILT-IN", "OTHER"]
            ),
            0
        )
        // Auto: focused window wins, cursor is fallback.
        XCTAssertEqual(
            SideDeckConfig.resolveScreenIndex(
                pinnedUUID: nil,
                focusedWindowDisplayUUID: "EXT-2",
                cursorDisplayUUID: "BUILT-IN",
                screenUUIDs: ["BUILT-IN", "EXT-2"]
            ),
            1
        )
        XCTAssertEqual(
            SideDeckConfig.resolveScreenIndex(
                pinnedUUID: nil,
                focusedWindowDisplayUUID: nil,
                cursorDisplayUUID: "EXT-2",
                screenUUIDs: ["BUILT-IN", "EXT-2"]
            ),
            1
        )
    }

    /// SD-8: the shared swap exchanges both edges at once, and is its own inverse.
    func testTheSharedSwapExchangesBothEdges() {
        let shipped = SideDeckEdgeSwap.Sides(deck: .left, edgeBar: .right)
        let swapped = SideDeckEdgeSwap.exchange(shipped)
        XCTAssertEqual(swapped.deck, .right)
        XCTAssertEqual(swapped.edgeBar, .left)
        XCTAssertEqual(SideDeckEdgeSwap.exchange(swapped), shipped, "applying the swap twice is the identity")

        let bothRight = SideDeckEdgeSwap.Sides(deck: .right, edgeBar: .right)
        XCTAssertEqual(SideDeckEdgeSwap.exchange(bothRight), bothRight,
                       "two surfaces already on one edge cannot exchange anything")
    }

    // MARK: - SV-1/SV-2: the Vivid preset

    /// GR-1: graphite is the default — an install with no stored choice and a fresh config both come up
    /// graphite. The older presets are opt-outs, never migrations.
    func testGraphiteIsTheDefaultAndTheOlderPresetsAreOptOuts() throws {
        let suite = "SideDeckStyleDefaultTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SideDeckConfig.standard.stylePreset, .graphite)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults).stylePreset, .graphite,
                       "absence of the key means graphite, with no migration stamp")
        XCTAssertTrue(SideDeckConfig.standard.edgeControls, "the edge strip ships on")

        var classic = SideDeckConfig.standard
        classic.stylePreset = .classic
        classic.edgeControls = false
        classic.write(to: defaults)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults).stylePreset, .classic)
        XCTAssertFalse(SideDeckConfig.stored(in: defaults).edgeControls)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults), classic, "every field round-trips")
    }

    /// Classic restores today's deck exactly: no accent, no card wash, no panel wash. Every consumer treats a
    /// zero tint as "draw what the deck drew before", so this is the guard that keeps the old look intact.
    func testClassicCarriesNoColourAtAll() {
        for dark in [false, true] {
            let theme = SideDeckTheme(preset: .classic, isDark: dark)
            XCTAssertNil(theme.accent(for: .weather))
            XCTAssertEqual(theme.panelTint, 0)
            for tab in SideDeckTab.allCases {
                XCTAssertEqual(theme.cardTint(for: tab), 0)
            }
            XCTAssertEqual(theme.plateTint, 0)
        }
    }

    /// Vivid: every page has its own accent, every component is a real colour, and the tints stay low enough
    /// that contrast is carried by the glass rather than by the accent.
    func testEveryPageHasItsOwnAccentInRange() {
        let theme = SideDeckTheme(preset: .vivid, isDark: false)
        var seen: Set<String> = []
        for tab in SideDeckTab.allCases {
            let accent = theme.accent(for: tab)
            let colour = SideDeckAccents.vivid(tab)
            XCTAssertTrue(colour.isInRange, "\(tab.rawValue) has a component outside 0...1")
            XCTAssertNotNil(accent)
            seen.insert("\(colour.r),\(colour.g),\(colour.b)")
            XCTAssertGreaterThan(theme.cardTint(for: tab), 0)
            XCTAssertLessThanOrEqual(theme.cardTint(for: tab), 0.3)
        }
        XCTAssertLessThanOrEqual(theme.plateTint, 0.4)
        XCTAssertEqual(seen.count, SideDeckTab.allCases.count, "no two pages share an accent")
        XCTAssertGreaterThan(theme.panelTint, 0)
    }

    /// Dark mode lifts the accent without leaving the gamut, in both presets' terms.
    func testDarkAccentsLiftButStayInRange() {
        for tab in SideDeckTab.allCases {
            let light = SideDeckAccents.vivid(tab)
            let dark = light.resolved(dark: true)
            XCTAssertTrue(dark.isInRange)
            XCTAssertGreaterThanOrEqual(dark.r + dark.g + dark.b, light.r + light.g + light.b)
        }
    }

    /// SV-1: persistence, proved rather than assumed — a config written and read back keeps both style presets
    /// and the edge-control flag, through the real defaults domain.
    func testStylePresetAndEdgeControlsRoundTripThroughDefaults() throws {
        let suite = "SideDeckStyleRoundTripTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for preset in SideDeckStylePreset.allCases {
            for controls in [true, false] {
                var config = SideDeckConfig.standard
                config.stylePreset = preset
                config.edgeControls = controls
                config.write(to: defaults)

                let read = SideDeckConfig.stored(in: defaults)
                XCTAssertEqual(read.stylePreset, preset, "\(preset.rawValue) survives the write/read cycle")
                XCTAssertEqual(read.edgeControls, controls)
                XCTAssertEqual(read, config, "the whole config round-trips")
                XCTAssertEqual(defaults.string(forKey: SideDeckConfig.defaultsKey + ".stylePreset"), preset.rawValue)
            }
        }
    }

    /// An install written by a build that had no style key at all — only the old fields — reads back vivid with
    /// the edge controls on, and stays vivid after a write, without a migration stamp doing the work.
    func testAConfigWithNoStyleKeysDecodesAsGraphite() throws {
        let suite = "SideDeckLegacyConfigTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set("left", forKey: SideDeckConfig.defaultsKey + ".side")
        defaults.set(480.0, forKey: SideDeckConfig.defaultsKey + ".width")
        XCTAssertNil(defaults.string(forKey: SideDeckConfig.defaultsKey + ".stylePreset"))
        XCTAssertNil(defaults.object(forKey: SideDeckConfig.defaultsKey + ".edgeControls"))

        let legacy = SideDeckConfig.stored(in: defaults)
        XCTAssertEqual(legacy.stylePreset, .graphite, "a missing key is the new default, not a migration")
        XCTAssertTrue(legacy.edgeControls)
        XCTAssertEqual(legacy.width, 480, "the old fields are still honoured")

        legacy.write(to: defaults)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults).stylePreset, .graphite)
        XCTAssertEqual(SideDeckConfig.stored(in: defaults), legacy)
    }

    /// SV-6: the Weather page's Style/Layout selection is stored on the keys the rest of the app uses, survives a
    /// round trip for every case, and falls back to the app's defaults when nothing has been chosen.
    func testWeatherStyleAndLayoutSelectionPersist() throws {
        let suite = "SideDeckWeatherStyleTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(SideDeckWeatherStyle.hero(in: defaults), .scene)
        XCTAssertEqual(SideDeckWeatherStyle.layout(in: defaults), .fullScreen)
        XCTAssertEqual(SideDeckWeatherStyle.defaultHero, .scene)
        XCTAssertEqual(SideDeckWeatherStyle.defaultLayout, .fullScreen)
        // The deck writes and the standalone weather surfaces read the same two keys — no second pair.
        XCTAssertEqual(SideDeckWeatherStyle.heroKey, WeatherHeroStyle.storageKey)
        XCTAssertEqual(SideDeckWeatherStyle.layoutKey, WeatherLayoutPreset.storageKey)

        for hero in WeatherHeroStyle.allCases {
            for layout in WeatherLayoutPreset.allCases {
                SideDeckWeatherStyle.write(hero: hero, layout: layout, to: defaults)
                XCTAssertEqual(SideDeckWeatherStyle.hero(in: defaults), hero)
                XCTAssertEqual(SideDeckWeatherStyle.layout(in: defaults), layout)
                XCTAssertEqual(defaults.string(forKey: WeatherHeroStyle.storageKey), hero.rawValue)
                XCTAssertEqual(defaults.string(forKey: WeatherLayoutPreset.storageKey), layout.rawValue)
            }
        }

        // A garbage value falls back instead of blanking the picker.
        defaults.set("not-a-style", forKey: WeatherHeroStyle.storageKey)
        defaults.set("not-a-layout", forKey: WeatherLayoutPreset.storageKey)
        XCTAssertEqual(SideDeckWeatherStyle.hero(in: defaults), .scene)
        XCTAssertEqual(SideDeckWeatherStyle.layout(in: defaults), .fullScreen)
    }

    /// SV-7: the strip is a wide-panel affordance only — vivid, opted in, and the panel wide enough for the
    /// two-column floor beside it.
    func testEdgeControlsOnlyShowWhenThePanelHasRoom() {
        let twoColumnPanel = SideDeckConfig.twoColumnMinimum + SideDeckMetrics.chromeWidth
        XCTAssertTrue(SideDeckEdgeControls.shows(preset: .vivid, enabled: true, panelWidth: twoColumnPanel))
        XCTAssertFalse(SideDeckEdgeControls.shows(preset: .vivid, enabled: true, panelWidth: twoColumnPanel - 1))
        XCTAssertFalse(SideDeckEdgeControls.shows(preset: .vivid, enabled: false, panelWidth: 900))
        XCTAssertFalse(SideDeckEdgeControls.shows(preset: .classic, enabled: true, panelWidth: 900))
        XCTAssertFalse(SideDeckEdgeControls.shows(preset: .vivid, enabled: true,
                                                  panelWidth: twoColumnPanel, identityStrip: true),
                       "the identity strip takes the room the strip needed")
    }

    /// The strip's arithmetic: clamped fills, integer percentages, and a badge that only ever reports the real
    /// system mute (this build has no Focus source).
    func testEdgeStripLevelsClampAndBadgeOnlyOnRealMute() {
        XCTAssertEqual(SideDeckEdgeControls.fill(-1), 0)
        XCTAssertEqual(SideDeckEdgeControls.fill(2), 1)
        XCTAssertEqual(SideDeckEdgeControls.percent(0.456), 46)
        XCTAssertEqual(SideDeckEdgeControls.percent(5), 100)
        XCTAssertEqual(SideDeckEdgeControls.stepped(0.50, direction: 1), 0.55, accuracy: 0.0001)
        XCTAssertEqual(SideDeckEdgeControls.stepped(0.50, direction: -1, fine: true), 0.49, accuracy: 0.0001)
        XCTAssertEqual(SideDeckEdgeControls.stepped(1, direction: 1), 1)
        XCTAssertEqual(SideDeckEdgeControls.badge(systemMuted: true, displayVolume: 0.5), .silent)
        XCTAssertEqual(SideDeckEdgeControls.badge(systemMuted: false, displayVolume: 0), .mutedDisplay)
        XCTAssertEqual(SideDeckEdgeControls.badge(systemMuted: false, displayVolume: nil), .none)
    }
}
