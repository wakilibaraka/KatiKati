import XCTest
@testable import KatiKati

/// 57a: the wheel-to-volume table behind the Control Center volume row.
final class ControlCenterScrollTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    func testPreciseTrackpadTravelAddsUpToSteps() {
        var state = ControlCenterScroll.State()
        // 3 pt is half a step: nothing yet, and nothing lost.
        XCTAssertNil(ControlCenterScroll.consume(deltaY: 3, precise: true, level: 0.5, state: &state, now: t0))
        // The other 3 pt completes it, upward.
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: 3, precise: true, level: 0.5, state: &state, now: t0 + 0.1),
                       0.5 + ControlCenterScroll.volumePerStep)
        // Downward at the next tick, from the new level.
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: -6, precise: true, level: 0.5125, state: &state, now: t0 + 0.2),
                       0.5125 - ControlCenterScroll.volumePerStep)
    }

    func testOneEventCanCarrySeveralSteps() {
        var state = ControlCenterScroll.State()
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: 18, precise: true, level: 0.2, state: &state, now: t0),
                       0.2 + 3 * ControlCenterScroll.volumePerStep)
    }

    func testRateLimitHoldsASecondStepBackUntilTheIntervalPasses() {
        var state = ControlCenterScroll.State()
        _ = ControlCenterScroll.consume(deltaY: 6, precise: true, level: 0.4, state: &state, now: t0)
        // Enough travel, but 40 ms after the last step: the level must not move.
        XCTAssertNil(ControlCenterScroll.consume(deltaY: 6, precise: true, level: 0.4125, state: &state, now: t0 + 0.04))
        // The travel was kept, so the next event past the interval spends it.
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: 0.0001, precise: true, level: 0.4125, state: &state, now: t0 + 0.061),
                       0.4125 + ControlCenterScroll.volumePerStep)
    }

    func testClampedAtBothEnds() {
        var state = ControlCenterScroll.State()
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: 60, precise: true, level: 0.99, state: &state, now: t0), 1)
        var other = ControlCenterScroll.State()
        XCTAssertEqual(ControlCenterScroll.consume(deltaY: -60, precise: true, level: 0.01, state: &other, now: t0), 0)
    }

    func testNotchedWheelCountsOneClickAsTwoStepsWhateverItsLineSize() {
        for lines in [CGFloat(1), 3, 0.5] {
            var state = ControlCenterScroll.State()
            let up = ControlCenterScroll.consume(deltaY: lines, precise: false, level: 0.5, state: &state, now: t0)
            XCTAssertEqual(up, 0.5 + 2 * ControlCenterScroll.volumePerStep, "up, line size \(lines)")
            var down = ControlCenterScroll.State()
            XCTAssertEqual(ControlCenterScroll.consume(deltaY: -lines, precise: false, level: 0.5, state: &down, now: t0),
                           0.5 - 2 * ControlCenterScroll.volumePerStep, "down, line size \(lines)")
        }
    }

    func testNoiseIsIgnored() {
        var state = ControlCenterScroll.State()
        XCTAssertNil(ControlCenterScroll.consume(deltaY: 0, precise: true, level: 0.5, state: &state, now: t0))
        XCTAssertEqual(state, ControlCenterScroll.State())
    }
}

/// The switch grid's 4-or-5-per-row choice.
final class ControlCenterLayoutTests: XCTestCase {
    /// The Bluetooth tile's rune is geometry, not a symbol: it must stay inside its square and keep
    /// the same optical proportion from the 11 pt Dock mark to the 32 pt hero tile.
    func testBluetoothRuneFitsAndScalesAtEveryTileSize() {
        let sides: [CGFloat] = [11, 13, 14, 16.6, 18, 32]
        var ratios: [CGFloat] = []
        for side in sides {
            let box = BluetoothRuneGeometry.bounds(in: side)
            XCTAssertGreaterThan(box.width, 0, "rune has no extent at \(side) pt")
            XCTAssertGreaterThanOrEqual(box.minX, 0)
            XCTAssertLessThanOrEqual(box.maxX, side)
            XCTAssertLessThanOrEqual(box.maxY, side)
            XCTAssertGreaterThan(BluetoothRuneGeometry.lineWidth(for: side), 0)
            XCTAssertEqual(BluetoothRuneGeometry.strokes.count, 3)
            ratios.append(box.width / side)
        }
        for ratio in ratios { XCTAssertEqual(ratio, ratios[0], accuracy: 0.0001) }
        XCTAssertEqual(ratios[0], 0.56, accuracy: 0.0001)
    }

    func testClassicPresetKeepsTodaysSectionOrder() {
        let classic = ControlCenterLayoutSpec.preset(.classic)
        XCTAssertEqual(classic.preset, .classic)
        XCTAssertEqual(classic.tiles.map(\.id), [
            .section(.header), .section(.peripherals), .section(.connectivity),
            .section(.nowPlaying), .section(.quickSettings), .section(.network), .section(.sliders),
            .section(.utilities), .section(.account),
        ])
        // Classic parity: every section is full width, so packing at four columns stacks them exactly
        // as the shipped panel did (one section per row, same order).
        XCTAssertTrue(classic.tiles.allSatisfy { $0.size == .hero })
        let rows = ControlCenterPacker.rows(classic.tiles, columns: 4)
        XCTAssertEqual(rows.map { $0.tiles.map(\.id) }, classic.tiles.map { [$0.id] })
        XCTAssertEqual(rows.map(\.columnsUsed), Array(repeating: 4, count: classic.tiles.count))
        XCTAssertEqual(ControlCenterLayoutSpec.preset(.custom), classic)
    }

    func testPackerFillsRowsWithoutClippingATile() {
        let tiles: [ControlCenterTileSpec] = [
            .init(id: .section(.header), size: .hero),
            .init(id: .section(.network), size: .wide),
            .init(id: .section(.utilities)),
            .init(id: .section(.account)),
        ]
        let rows = ControlCenterPacker.rows(tiles, columns: 4)
        XCTAssertEqual(rows.map { $0.tiles.count }, [1, 3])
        XCTAssertEqual(rows.map(\.columnsUsed), [4, 4])
        XCTAssertEqual(rows[1].tiles.map(\.id), [tiles[1].id, tiles[2].id, tiles[3].id])
    }

    func testPackerStartsANewRowWhenTheRemainderIsTooSmall() {
        let tiles: [ControlCenterTileSpec] = [
            .init(id: .section(.network), size: .wide),
            .init(id: .section(.utilities), size: .wide),
            .init(id: .section(.account), size: .wide),
        ]
        let rows = ControlCenterPacker.rows(tiles, columns: 4)
        XCTAssertEqual(rows.map { $0.tiles.count }, [2, 1])
        XCTAssertEqual(rows.map(\.columnsUsed), [4, 2])
    }

    func testPackerDegradesToOneColumnBelowFourHundredPoints() {
        XCTAssertEqual(ControlCenterPacker.columns(width: 300), 1)
        XCTAssertEqual(ControlCenterPacker.columns(width: 399), 1)
        XCTAssertEqual(ControlCenterPacker.columns(width: 400), 4)
        let rows = ControlCenterPacker.rows(ControlCenterLayoutSpec.preset(.bento).tiles, columns: 1)
        XCTAssertEqual(rows.count, ControlCenterLayoutSpec.preset(.bento).tiles.count)
        XCTAssertTrue(rows.allSatisfy { $0.columnsUsed == 1 })
    }

    func testDedupeOnlyHidesWhatTheHeaderAlreadyAnswers() {
        let on = ControlCenterDedupeOptions()
        XCTAssertTrue(ControlCenterDedupe.hidesSystemRow(hasBatteryPill: true, options: on))
        XCTAssertFalse(ControlCenterDedupe.hidesSystemRow(hasBatteryPill: false, options: on))
        var off = on
        off.singleBattery = false
        XCTAssertFalse(ControlCenterDedupe.hidesSystemRow(hasBatteryPill: true, options: off))

        XCTAssertFalse(ControlCenterDedupe.hidesNowPlaying(surfacesOn: [], options: on))
        XCTAssertTrue(ControlCenterDedupe.hidesNowPlaying(surfacesOn: [.notch], options: on))
        XCTAssertTrue(ControlCenterDedupe.hidesNowPlaying(surfacesOn: [.dock], options: on))
        var override = on
        override.showNowPlayingAnyway = true
        XCTAssertFalse(ControlCenterDedupe.hidesNowPlaying(surfacesOn: [.notch, .dock], options: override))
        override.singleNowPlaying = false
        override.showNowPlayingAnyway = false
        XCTAssertFalse(ControlCenterDedupe.hidesNowPlaying(surfacesOn: [.notch], options: override))
    }

    func testMenuBarModeRepurposesTheEdgeDeckOnceAndOnlyOnce() {
        let edge = ControlCenterEdgeRole.implied(by: .edge, hasBeenTold: false)
        XCTAssertEqual(edge.role, .controlCenter)
        XCTAssertFalse(edge.needsPrompt)

        let first = ControlCenterEdgeRole.implied(by: .menuBar, hasBeenTold: false)
        XCTAssertEqual(first.role, .backgroundActivity)
        XCTAssertTrue(first.needsPrompt)

        let later = ControlCenterEdgeRole.implied(by: .menuBar, hasBeenTold: true)
        XCTAssertEqual(later.role, .backgroundActivity)
        XCTAssertFalse(later.needsPrompt)
        XCTAssertEqual(ControlCenterSurfaceMode.parse("menuBar"), .menuBar)
        XCTAssertEqual(ControlCenterSurfaceMode.parse("bogus"), .edge)
    }

    /// The choice is a stored preference, not a session flag: it survives a re-read, names the host
    /// for both surfaces, and only the first move to the menu bar explains the change.
    func testSurfaceChoicePersistsAndDrivesBothHosts() {
        let defaults = TestDefaults.make("ControlCenterSurface", for: self)
        let key = ControlCenterSurfaceMode.storageKey
        XCTAssertEqual(key, "com.katikati.controlcenter.surface")
        XCTAssertEqual(ControlCenterEdgeRole.promptSeenKey,
                       "com.katikati.controlcenter.menuBarRolePromptSeen")

        // Nothing stored yet: standalone, exactly today's behaviour.
        let unset = ControlCenterSurfaceMode.parse(defaults.string(forKey: key))
        XCTAssertEqual(unset, .edge)
        XCTAssertFalse(unset.hostsControlCentreInMenuBar)
        XCTAssertEqual(unset.edgeDeckRole, .controlCenter)

        defaults.set(ControlCenterSurfaceMode.menuBar.rawValue, forKey: key)
        let chosen = ControlCenterSurfaceMode.parse(defaults.string(forKey: key))
        XCTAssertEqual(chosen, .menuBar)
        XCTAssertTrue(chosen.hostsControlCentreInMenuBar)
        XCTAssertEqual(chosen.edgeDeckRole, .backgroundActivity)

        let first = ControlCenterEdgeRole.implied(
            by: chosen,
            hasBeenTold: defaults.bool(forKey: ControlCenterEdgeRole.promptSeenKey))
        XCTAssertEqual(first.role, .backgroundActivity)
        XCTAssertTrue(first.needsPrompt)

        defaults.set(true, forKey: ControlCenterEdgeRole.promptSeenKey)
        let second = ControlCenterEdgeRole.implied(
            by: chosen,
            hasBeenTold: defaults.bool(forKey: ControlCenterEdgeRole.promptSeenKey))
        XCTAssertEqual(second.role, .backgroundActivity)
        XCTAssertFalse(second.needsPrompt, "the prompt is a one-time explanation")

        defaults.set(ControlCenterSurfaceMode.edge.rawValue, forKey: key)
        let restored = ControlCenterSurfaceMode.parse(defaults.string(forKey: key))
        XCTAssertEqual(restored, .edge)
        XCTAssertFalse(restored.hostsControlCentreInMenuBar)
        XCTAssertEqual(restored.edgeDeckRole, .controlCenter)
        XCTAssertFalse(ControlCenterEdgeRole.implied(by: restored, hasBeenTold: true).needsPrompt)
    }

    /// One host decision drives both surfaces: in every mode exactly one shows Control Centre, and
    /// menu-bar mode resolves the standalone panel to background activity (never a duplicate grid).
    func testHostResolvesExactlyOneSurfacePerMode() {
        for mode in ControlCenterSurfaceMode.allCases {
            let hosting = ControlCenterHosting.resolve(mode)
            XCTAssertEqual(hosting.mode, mode)
            XCTAssertTrue(hosting.isExclusive, "Hub and dropdown must not stack in \(mode)")
            XCTAssertNotEqual(hosting.menuBarShowsControlCentre, hosting.standaloneShowsControlCentre)
        }

        let menuBar = ControlCenterHosting.resolve(.menuBar)
        XCTAssertEqual(menuBar.menuBar, .controlCentre)
        XCTAssertEqual(menuBar.standalone, .backgroundActivity)
        XCTAssertTrue(menuBar.standaloneShowsBackgroundActivity)
        XCTAssertFalse(menuBar.standaloneShowsControlCentre)

        let edge = ControlCenterHosting.resolve(.edge)
        XCTAssertEqual(edge.menuBar, .creativeHub)
        XCTAssertEqual(edge.standalone, .controlCenter)
        XCTAssertFalse(edge.standaloneShowsBackgroundActivity)
        XCTAssertTrue(edge.standaloneShowsControlCentre)
    }

    func testGlassParsesKnownValuesAndFallsBack() {
        XCTAssertEqual(ControlCenterGlassStyle.parse(nil), .semi)
        XCTAssertEqual(ControlCenterGlassStyle.parse("nonsense"), .semi)
        XCTAssertEqual(ControlCenterGlassStyle.parse("tinted"), .tinted)
        XCTAssertLessThan(ControlCenterGlassStyle.clear.cardAlpha, ControlCenterGlassStyle.tinted.cardAlpha)
    }

    func testLayoutCodecRoundTripsAndRejectsGarbage() {
        let spec = ControlCenterLayoutSpec.preset(.modular)
        let decoded = ControlCenterLayoutCodec.decode(ControlCenterLayoutCodec.encode(spec))
        XCTAssertEqual(decoded, spec)
        XCTAssertNil(ControlCenterLayoutCodec.decode(nil))
        XCTAssertNil(ControlCenterLayoutCodec.decode("v1|modular|modular|"))
        XCTAssertNil(ControlCenterLayoutCodec.decode("v0|modular|modular|section.header:hero"))
        let tolerant = ControlCenterLayoutCodec.decode("v1|bento|bento|section.header:hero,bogus.x:wide,section.network:wide")
        XCTAssertEqual(tolerant?.tiles.map(\.id), [.section(.header), .section(.quickSettings), .section(.network)])
        XCTAssertEqual(tolerant?.tiles.last?.size, .wide)
    }

    func testOldCustomLayoutMigratesTheGridNextToMusic() {
        let raw = "v1|custom|bento|section.header:hero,section.nowPlaying:wide,section.peripherals:hero,section.network:wide"
        guard let decoded = ControlCenterLayoutCodec.decode(raw) else { return XCTFail("old custom layout did not decode") }
        XCTAssertEqual(decoded.tiles.map(\.id), [
            .section(.header), .section(.nowPlaying), .section(.quickSettings),
            .section(.peripherals), .section(.network),
        ])
        XCTAssertEqual(decoded.tiles.first { $0.id == .section(.quickSettings) }?.size, .hero)
        XCTAssertEqual(decoded.tiles.first { $0.id == .section(.nowPlaying) }?.size, .wide)
        XCTAssertEqual(decoded.preset, .custom)
        XCTAssertEqual(decoded.basedOn, .bento)
        XCTAssertEqual(ControlCenterLayoutCodec.decode(ControlCenterLayoutCodec.encode(decoded)), decoded)
    }

    /// Once the grid has its own tile, excluding it in Settings must persist. A v2 layout keeps an
    /// explicit exclusion, while the v1 legacy path still repairs old profiles.
    func testNewLayoutCanExcludeTheGridAndRoundTrips() {
        let withoutGrid = ControlCenterLayoutSpec(
            preset: .custom, basedOn: .classic,
            tiles: [.init(id: .section(.header), size: .hero), .init(id: .section(.network), size: .hero)])
        let encoded = ControlCenterLayoutCodec.encode(withoutGrid)
        XCTAssertTrue(encoded.hasPrefix("v2|"))
        XCTAssertEqual(ControlCenterLayoutCodec.decode(encoded), withoutGrid)
        XCTAssertNil(ControlCenterLayoutCodec.decode("v1|modular|modular|"))
    }

    func testQuickSettingsMigrationRepairsDuplicatesOnce() {
        let raw = "v1|custom|classic|section.nowPlaying:hero,section.quickSettings:wide,section.quickSettings:hero,section.network:wide"
        guard let decoded = ControlCenterLayoutCodec.decode(raw) else { return XCTFail("layout did not decode") }
        XCTAssertEqual(decoded.tiles.map(\.id), [.section(.nowPlaying), .section(.quickSettings), .section(.network)])
        XCTAssertEqual(decoded.tiles.filter { $0.id == .section(.quickSettings) }.count, 1)
        XCTAssertEqual(decoded.tiles.first { $0.id == .section(.quickSettings) }?.size, .wide)
    }

    func testPackerKeepsTheGridIndependent() {
        let tiles: [ControlCenterTileSpec] = [
            .init(id: .section(.nowPlaying), size: .wide),
            .init(id: .section(.quickSettings), size: .hero),
            .init(id: .section(.network), size: .wide),
        ]
        let rows = ControlCenterPacker.rows(tiles, columns: 4)
        XCTAssertEqual(rows.map { $0.tiles.map(\.id) }, [
            [.section(.nowPlaying)], [.section(.quickSettings)], [.section(.network)],
        ])
        XCTAssertEqual(rows.map(\.columnsUsed), [2, 4, 2])
        let single = ControlCenterPacker.rows(ControlCenterLayoutSpec.preset(.classic).tiles, columns: 1)
        XCTAssertEqual(single.count, ControlCenterLayoutSpec.preset(.classic).tiles.count)
    }

    func testSettingsReorderAndInclusionArePureCustomEdits() {
        let start = ControlCenterLayoutSpec.preset(.classic)
        guard let moved = start.moving(.section(.quickSettings), by: -1) else { return XCTFail("move refused") }
        XCTAssertEqual(moved.preset, .custom)
        XCTAssertEqual(moved.basedOn, .classic)
        guard let gridIndex = moved.tiles.firstIndex(where: { $0.id == .section(.quickSettings) }),
              let nowPlayingIndex = moved.tiles.firstIndex(where: { $0.id == .section(.nowPlaying) }) else {
            return XCTFail("tiles disappeared")
        }
        XCTAssertEqual(gridIndex + 1, nowPlayingIndex)
        guard let removed = start.setting(.section(.quickSettings), included: false) else { return XCTFail("remove refused") }
        XCTAssertFalse(removed.tiles.contains { $0.id == .section(.quickSettings) })
        guard let restored = removed.setting(.section(.quickSettings), included: true) else { return XCTFail("restore refused") }
        XCTAssertTrue(restored.tiles.contains { $0.id == .section(.quickSettings) })
        let onlyHeader = ControlCenterLayoutSpec(preset: .custom, basedOn: .classic, tiles: [.init(id: .section(.header), size: .hero)])
        XCTAssertNil(onlyHeader.setting(.section(.header), included: false), "the last tile cannot be removed")
    }

    func testTileTokensRoundTripAndUnknownTokensDrop() {
        XCTAssertEqual(ControlCenterTileID(token: "section.nowPlaying"), .section(.nowPlaying))
        XCTAssertEqual(ControlCenterTileID(token: "section.nowPlaying")?.token, "section.nowPlaying")
        XCTAssertEqual(ControlCenterTileID(token: "toggle.nonsense"), nil)
        XCTAssertEqual(ControlCenterTileID(token: "section.nope"), nil)
    }
}

final class ControlCenterGridTests: XCTestCase {
    func testRowsRoundUp() {
        XCTAssertEqual(ControlCenterGrid.rows(count: 16, columns: 4), 4)
        XCTAssertEqual(ControlCenterGrid.rows(count: 16, columns: 5), 4)
        XCTAssertEqual(ControlCenterGrid.rows(count: 17, columns: 4), 5)
        XCTAssertEqual(ControlCenterGrid.rows(count: 17, columns: 5), 4)
        XCTAssertEqual(ControlCenterGrid.rows(count: 0, columns: 4), 0)
    }

    /// Room for four rows keeps the balanced 4 × 4 grid.
    func testFourFittingRowsKeepFourAcross() {
        XCTAssertEqual(ControlCenterGrid.columns(count: 16, rowsFit: 4), 4)
        XCTAssertEqual(ControlCenterGrid.columns(count: 16, rowsFit: 6), 4)
    }

    /// A short panel that can only hold three rows goes five per row.
    func testThreeFittingRowsGoFiveAcross() {
        XCTAssertEqual(ControlCenterGrid.columns(count: 16, rowsFit: 3), 5)
    }

    func testEmptyGridAndZeroRowsFallBackToFour() {
        XCTAssertEqual(ControlCenterGrid.columns(count: 0, rowsFit: 4), 4)
        XCTAssertEqual(ControlCenterGrid.columns(count: 16, rowsFit: 0), 4)
    }

    func testMicMuteTransitionPreservesPreMuteVolume() {
        let muted = QuickToggleID.resolvedMicTransition(turningMuteOn: true, currentInputVolume: 85, savedPrevious: 70)
        XCTAssertEqual(muted.targetVolume, 0)
        XCTAssertEqual(muted.nextSavedPrevious, 85)

        let unmuted = QuickToggleID.resolvedMicTransition(turningMuteOn: false, currentInputVolume: 0, savedPrevious: muted.nextSavedPrevious)
        XCTAssertEqual(unmuted.targetVolume, 85)
        XCTAssertEqual(unmuted.nextSavedPrevious, 85)

        let floored = QuickToggleID.resolvedMicTransition(turningMuteOn: false, currentInputVolume: 0, savedPrevious: 15)
        XCTAssertEqual(floored.targetVolume, 40)
    }

    func testVPNServiceParserParsesMultipleServices() {
        let sample = """
        Available network connection services in the current set (*=enabled):
        * (Connected)      11111111-2222-3333-4444-555555555555 PPP --> L2TP       "Corp VPN"                     [PPP:L2TP]
        * (Disconnected)   AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE IPSec              "Personal WireGuard"           [IPSec]
        """
        let entries = VPNServiceParser.parse(sample)
        XCTAssertEqual(entries, [
            VPNServiceParser.Entry(id: "11111111-2222-3333-4444-555555555555", name: "Corp VPN", connected: true),
            VPNServiceParser.Entry(id: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", name: "Personal WireGuard", connected: false)
        ])
    }
}

/// The panel's copy sits on a translucent card over the wallpaper, so the dock's bar-calibrated
/// subtitle tint is not enough on its own.
final class ControlCenterReadabilityTests: XCTestCase {
    func testSubtitleInkIsRaisedToTheFloorAndNeverDimmed() {
        XCTAssertEqual(ControlCenterReadability.secondaryAlpha(0.55), 0.72, accuracy: 0.0001)
        XCTAssertEqual(ControlCenterReadability.secondaryAlpha(0.60), 0.72, accuracy: 0.0001)
        XCTAssertEqual(ControlCenterReadability.secondaryAlpha(0.90), 0.90, accuracy: 0.0001)
        XCTAssertEqual(ControlCenterReadability.secondaryAlpha(1.20), 1, accuracy: 0.0001)

        XCTAssertEqual(DockTint.white(0.60).withMinimumOpacity(0.72), DockTint.white(0.72))
        XCTAssertEqual(DockTint.black(0.9).withMinimumOpacity(0.72), DockTint.black(0.9))
        XCTAssertEqual(DockTint.black(0.9).withMinimumOpacity(3).opacity, 1)
    }

    func testEveryFinishDrawsAVisibleCardWash() {
        for style in ControlCenterGlassStyle.allCases {
            let alpha = ControlCenterReadability.cardAlpha(for: style)
            XCTAssertGreaterThanOrEqual(alpha, 0.10 - 1e-9, "\(style) draws a wash that vanishes")
            XCTAssertLessThanOrEqual(alpha, 1)
        }
        // The clear finish used to be 5 %: on a photograph the card and the ink both disappeared.
        XCTAssertGreaterThan(ControlCenterReadability.cardAlpha(for: .clear),
                             ControlCenterGlassStyle.clear.cardAlpha)
        XCTAssertEqual(ControlCenterReadability.cardAlpha(for: .tinted),
                       ControlCenterGlassStyle.tinted.cardAlpha, accuracy: 1e-9)
    }

    func testCaptionFloorsBeatTheOldSmallestSizes() {
        XCTAssertGreaterThanOrEqual(ControlCenterReadability.captionSize, 10.5)
        XCTAssertGreaterThanOrEqual(ControlCenterReadability.detailSize, 10)
        XCTAssertGreaterThan(ControlCenterReadability.minimumLabelScale, 0.62,
                             "a squeeze must not shrink a caption to six points")
    }
}

/// CC-4 edit mode: a drop is one pure function, and the result is what gets stored, so the panel and
/// the relaunch read the same order.
final class ControlCenterEditTests: XCTestCase {
    private let account = ControlCenterTileID.section(.account)
    private let utilities = ControlCenterTileID.section(.utilities)
    private let network = ControlCenterTileID.section(.network)

    func testMoveLandsTheTileInFrontOfItsTarget() {
        let start = ControlCenterLayoutSpec.preset(.modular)
        let moved = start.move(account, before: network)
        XCTAssertNotNil(moved)
        guard let moved else { return }
        XCTAssertEqual(moved.preset, .custom, "an edit is a Custom layout")
        XCTAssertEqual(moved.basedOn, .modular, "Custom remembers the preset it came from")
        XCTAssertEqual(moved.tiles.count, start.tiles.count)
        let ids = moved.tiles.map(\.id)
        guard let accountIndex = ids.firstIndex(of: account),
              let networkIndex = ids.firstIndex(of: network) else {
            return XCTFail("the moved tile or its target disappeared")
        }
        XCTAssertEqual(accountIndex + 1, networkIndex)
    }

    func testMoveUpwardsKeepsEveryOtherTileInOrder() {
        let start = ControlCenterLayoutSpec.preset(.classic)
        let moved = start.move(account, before: .section(.header))
        guard let moved else { return XCTFail("moving to the top was refused") }
        XCTAssertEqual(moved.tiles.first?.id, account)
        XCTAssertEqual(moved.tiles.dropFirst().map(\.id),
                       start.tiles.map(\.id).filter { $0 != account })
    }

    func testMoveThatChangesNothingIsRefused() {
        let start = ControlCenterLayoutSpec.preset(.bento)
        XCTAssertNil(start.move(account, before: account))
        XCTAssertNil(start.move(.section(.header), before: .toggle(.vpn)),
                     "a target outside the layout would silently drop the drag")
        XCTAssertNil(start.move(.toggle(.vpn), before: account))
    }

    func testACustomEditKeepsItsOriginalBasedOn() {
        guard let edited = ControlCenterLayoutSpec.preset(.classic).move(account, before: network),
              let again = edited.move(utilities, before: network) else {
            return XCTFail("second edit refused")
        }
        XCTAssertEqual(again.preset, .custom)
        XCTAssertEqual(again.basedOn, .classic)
    }

    func testStoreWritesTheLayoutAndThePresetTogether() throws {
        let suite = try XCTUnwrap(UserDefaults(suiteName: "cc-edit-store-tests"))
        suite.removePersistentDomain(forName: "cc-edit-store-tests")
        defer { suite.removePersistentDomain(forName: "cc-edit-store-tests") }
        guard let edited = ControlCenterLayoutSpec.preset(.classic).move(account, before: network) else {
            return XCTFail("move refused")
        }
        ControlCenterLayoutCodec.store(edited, suite)

        XCTAssertEqual(suite.string(forKey: ControlCenterPreset.storageKey),
                       ControlCenterPreset.custom.rawValue)
        let stored = ControlCenterLayoutCodec.decode(suite.string(forKey: ControlCenterLayoutCodec.storageKey))
        XCTAssertEqual(stored, edited, "what is stored is what the panel will draw after relaunch")
        XCTAssertEqual(stored?.preset, .custom)
        XCTAssertEqual(stored?.basedOn, .classic)
    }
}
