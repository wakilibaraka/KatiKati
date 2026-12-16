import Foundation
import XCTest
@testable import KatiKati

/// Phase 0 bridge tests. Mirrors `WijetiCoreTests/WijetiBridgeTests` so both sides of the contract
/// are pinned by the same expectations. Liveness is injected: alive, dead and a recycled pid are
/// decided by the test, never by the machine running it.
final class WijetiBridgeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WijetiBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var paths: BridgePaths { BridgePaths(directory: directory) }
    private func peer(_ pid: Int32, _ bundle: String, at now: TimeInterval = 100) -> BridgePeer {
        BridgePeer(pid: pid, bundleIdentifier: bundle, updatedAt: now)
    }

    func testKatiKatiStateRoundTrips() throws {
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            delegatedSurfaces: [.wallpaper, .lockScreen],
            wallpaperHandoff: WallpaperHandoff(phase: .released,
                                               originalURLsByDisplayUUID: ["A1": "file:///w/one.jpg"],
                                               changedAt: 99),
            sharedData: SharedData(weather: WeatherSnapshot(temperatureCelsius: 18),
                                   calendarEvents: [CalendarEventSnapshot(id: "e1", title: "Standup",
                                                                          start: 10, end: 20)]),
            lockScreen: LockScreenState(enabled: true, detail: .busyOnly)
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        XCTAssertEqual(file.read(KatiKatiBridgeState.self), state)
    }

    func testWijetiStateRoundTrips() throws {
        let state = WijetiBridgeState(
            peer: peer(42, BridgeContract.wijetiBundleID),
            claimedSurfaces: [.wallpaper, .desktopWidgets],
            wallpaper: WallpaperPublication(mode: "time", owner: "wijeti",
                                            accentHexes: ["#112233"], paintedAt: 120, paintedFile: "/tmp/a.jpg"),
            widgets: [WidgetPublication(id: "DigitalClock.widget", title: "Clock", screens: [1],
                                        inBackground: true,
                                        frame: WidgetSlot(slot: 2, x: 24, y: 24, width: 300, height: 120))],
            lockScreenTokens: ["material": "glass"]
        )
        let file = BridgeFile(url: paths.wijetiState)
        try file.write(state)
        XCTAssertEqual(file.read(WijetiBridgeState.self), state)
    }

    func testWritesPreserveUnknownKeys() throws {
        let file = BridgeFile(url: paths.wijetiState)
        try Data(#"{"writtenByANewerBuild":true,"schemaVersion":1}"#.utf8).write(to: file.url)
        try file.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID)))
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any]
        XCTAssertEqual(raw?["writtenByANewerBuild"] as? Bool, true)
    }

    func testWritingOneFileNeverTouchesTheOther() throws {
        let katiKati = BridgeFile(url: paths.katiKatiState)
        let wijeti = BridgeFile(url: paths.wijetiState)
        try katiKati.write(KatiKatiBridgeState(peer: peer(41, BridgeContract.katiKatiBundleID)))
        let before = try Data(contentsOf: katiKati.url)
        try wijeti.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID)))
        XCTAssertEqual(try Data(contentsOf: katiKati.url), before)
    }

    func testLivenessStates() {
        let alive: (Int32, String) -> Bool = { _, _ in true }
        let expected = BridgeContract.wijetiBundleID
        XCTAssertEqual(BridgePeer.status(of: nil, expectedBundleID: expected, isAlive: alive), .notInstalled)
        XCTAssertEqual(BridgePeer.status(of: peer(42, expected), expectedBundleID: expected, isAlive: alive), .running)
        XCTAssertEqual(BridgePeer.status(of: peer(42, expected), expectedBundleID: expected, isAlive: { _, _ in false }),
                       .stopped)
        XCTAssertEqual(BridgePeer.status(of: peer(42, "com.example.other"), expectedBundleID: expected, isAlive: alive),
                       .stopped)
    }

    func testUnknownHandoffPhaseReadsAsIdle() throws {
        let json = #"{"phase":"quantum","originalURLsByDisplayUUID":{},"changedAt":1}"#
        let handoff = try JSONDecoder().decode(WallpaperHandoff.self, from: Data(json.utf8))
        XCTAssertEqual(handoff.phase, .idle)
    }

    func testPrivateDetailHidesNamesButKeepsShape() {
        let shared = SharedData(
            weather: WeatherSnapshot(temperatureCelsius: 21, place: "Nairobi"),
            nowPlaying: NowPlayingSnapshot(title: "Song", artist: "Band", album: "LP", isPlaying: true),
            calendarEvents: [CalendarEventSnapshot(id: "e1", title: "Board meeting", start: 1, end: 2)]
        )
        let redacted = shared.redacted(for: .busyOnly)
        XCTAssertEqual(redacted.calendarEvents.first?.title, "Busy")
        XCTAssertEqual(redacted.calendarEvents.first?.start, 1)
        XCTAssertEqual(redacted.nowPlaying?.title, "Song")
        XCTAssertEqual(redacted.nowPlaying?.artist, "Band")
        XCTAssertEqual(redacted.nowPlaying?.isPlaying, true)
        XCTAssertEqual(redacted.weather?.temperatureCelsius, 21)
        XCTAssertEqual(shared.redacted(for: .titles), shared)
    }

    func testOwnerMatrix() {
        let katiKati = KatiKatiBridgeState(peer: peer(41, BridgeContract.katiKatiBundleID),
                                           delegatedSurfaces: [.wallpaper])
        let claimed = WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID),
                                        claimedSurfaces: [.wallpaper])
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: katiKati, wijeti: claimed,
                                               wijetiRunning: true), .wijeti)
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: katiKati, wijeti: claimed,
                                               wijetiRunning: false), .katiKati)
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: nil, wijeti: claimed,
                                               wijetiRunning: true), .conflict)
        XCTAssertEqual(BridgeArbitration.owner(of: .wallpaper, katiKati: nil, wijeti: claimed,
                                               wijetiRunning: false), .katiKati)
    }

    func testBridgeFileWriteSetsRestrictivePermissionsAndLeavesNoTempFiles() throws {
        let nestedDir = paths.directory.appendingPathComponent("nested-bridge", isDirectory: true)
        let stateURL = nestedDir.appendingPathComponent("wijeti-state.json")
        let file = BridgeFile(url: stateURL)

        try file.write(WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID)))
        try file.write(WijetiBridgeState(peer: peer(43, BridgeContract.wijetiBundleID)))

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: nestedDir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: stateURL.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertEqual((fileAttrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let entries = try FileManager.default.contentsOfDirectory(atPath: nestedDir.path)
        XCTAssertEqual(entries, ["wijeti-state.json"])
    }

    func testRouterRoundTrips() {
        let actions: [WijetiAction] = [
            .library(category: "Weather"),
            .addWidget(id: "DigitalClock.widget"),
            .wallpaperFolder(path: "/Users/me/Pictures/Wallpapers"),
        ]
        for action in actions {
            XCTAssertEqual(WijetiURLRouter.action(from: WijetiURLRouter.url(for: action)), action)
        }
        XCTAssertNil(WijetiURLRouter.action(from: URL(string: "https://example.com/library")!))
    }

    // MARK: - Dock clearance (shared with Wijeti's widget placement)

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    /// Menu bar on top, so the visible frame stops 30 pt short of the screen's top edge.
    private var visible: CGRect { CGRect(x: 0, y: 0, width: 1440, height: 870) }

    private func band(_ rect: CGRect, edge: String = "bottom", autoHide: Bool = false) -> DockBand {
        DockBand(displayUUID: "A1", rect: DesktopDockClearance.bridge(rect), edge: edge,
                 autoHide: autoHide, updatedAt: 1)
    }

    func testDockBandEdgeFollowsTheBar() {
        let cases: [(CGRect, String)] = [
            (CGRect(x: 320, y: 0, width: 800, height: 74), "bottom"),
            (CGRect(x: 0, y: 30, width: 60, height: 700), "left"),
            (CGRect(x: 1380, y: 30, width: 60, height: 700), "right"),
            (CGRect(x: 320, y: 826, width: 800, height: 74), "top"),
        ]
        for (rect, expected) in cases {
            let band = DesktopDockClearance.band(frame: rect, displayUUID: "A1",
                                                 screenFrame: screen, autoHide: false)
            XCTAssertEqual(band?.edge, expected, "(\(rect)) should hug the \(expected) edge")
        }
    }

    func testWorkAreaTrimsABottomDockByItsHeightPlusGap() {
        let area = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen,
            bands: [band(CGRect(x: 320, y: 0, width: 800, height: 74))], policy: .keepClear
        )
        XCTAssertEqual(area.minY, 74 + DesktopDockClearance.gap, accuracy: 0.001)
        XCTAssertEqual(area.height, 870 - 82, accuracy: 0.001)
        XCTAssertEqual(area.width, 1440, accuracy: 0.001)
    }

    func testWorkAreaTrimsSideDocks() {
        let left = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 60, height: 900), edge: "left")],
            policy: .keepClear
        )
        XCTAssertEqual(left.minX, 68, accuracy: 0.001)
        XCTAssertEqual(left.width, 1440 - 68, accuracy: 0.001)
        XCTAssertEqual(left.height, 870, accuracy: 0.001)

        let right = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen,
            bands: [band(CGRect(x: 1380, y: 0, width: 60, height: 900), edge: "right")],
            policy: .keepClear
        )
        XCTAssertEqual(right.width, 1372, accuracy: 0.001)
        XCTAssertEqual(right.maxX, 1372, accuracy: 0.001)
    }

    func testAutoHiddenAndForcedBandsReserveNothing() {
        let hidden = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 1440, height: 74), autoHide: true)],
            policy: .keepClear
        )
        XCTAssertEqual(hidden, visible)

        let forced = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen,
            bands: [band(CGRect(x: 0, y: 0, width: 1440, height: 74))],
            policy: .allowUnderDock
        )
        XCTAssertEqual(forced, visible)
    }

    func testReserveIsWhatTheDockTook() {
        let band = self.band(CGRect(x: 0, y: 0, width: 1440, height: 74))
        let area = DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen, bands: [band], policy: .keepClear
        )
        let reserve = DesktopDockClearance.reserve(visibleFrame: visible, workArea: area)
        XCTAssertEqual(reserve.height, 82, accuracy: 0.001)
        XCTAssertEqual(reserve.width, 0, accuracy: 0.001)
        XCTAssertTrue(DesktopDockClearance.isCovered(
            CGRect(x: 100, y: 10, width: 200, height: 120), screenFrame: screen, bands: [band]
        ))
        XCTAssertFalse(DesktopDockClearance.isCovered(
            CGRect(x: 100, y: 200, width: 200, height: 120), screenFrame: screen, bands: [band]
        ))
    }

    func testPolicyDefaultsAndUnknownValues() {
        XCTAssertEqual(DesktopDockClearance.policy(raw: nil), .keepClear)
        XCTAssertEqual(DesktopDockClearance.policy(raw: "nonsense"), .keepClear)
        XCTAssertEqual(DesktopDockClearance.policy(raw: "allowUnderDock"), .allowUnderDock)
        XCTAssertEqual(DesktopDockClearance.overlap(raw: nil), .spread)
        XCTAssertEqual(DesktopDockClearance.overlap(raw: "nonsense"), .spread)
        XCTAssertEqual(DesktopDockClearance.overlap(raw: "stack"), .stack)
    }

    func testDockBandsAndLayoutRoundTripThroughTheStateFile() throws {
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            delegatedSurfaces: [],
            dockBands: [band(CGRect(x: 0, y: 0, width: 1440, height: 74))],
            widgetLayout: WidgetLayoutPublication(dockClearance: "allowUnderDock", overlap: "stack")
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        let read = try XCTUnwrap(file.read(KatiKatiBridgeState.self))
        XCTAssertEqual(read, state)
        XCTAssertEqual(read.dockBands.first?.rect.height, 74)
        XCTAssertEqual(read.widgetLayout.dockClearance, "allowUnderDock")
    }

    // MARK: - The Settings › Desktop Layout switches

    /// A scratch `UserDefaults` that keeps its values in memory, so the switch tests neither read
    /// nor write the real policy keys. It is a real `UserDefaults`, so `DesktopPlacementSwitch`
    /// runs against the same API as `.standard`; a suite-backed one would leave a plist husk in the
    /// Preferences folder even after its domain is removed, and a run must not mark the machine.
    final class ScratchDefaults: UserDefaults {
        private var storage: [String: Any] = [:]

        /// What a relaunch gets: a brand-new defaults object holding the values written so far.
        func relaunched() -> ScratchDefaults {
            let copy = ScratchDefaults()
            copy.storage = storage
            return copy
        }

        override func object(forKey defaultName: String) -> Any? { storage[defaultName] }
        override func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
        override func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
        override func string(forKey defaultName: String) -> String? { storage[defaultName] as? String }
        override func bool(forKey defaultName: String) -> Bool { storage[defaultName] as? Bool ?? false }
        override func dictionaryRepresentation() -> [String: Any] { storage }
    }

    private var bottomBand: DockBand {
        band(CGRect(x: 0, y: 0, width: 1440, height: 74))
    }

    private func workArea(_ policy: DockClearance) -> CGRect {
        DesktopDockClearance.workArea(
            visibleFrame: visible, screenFrame: screen, bands: [bottomBand], policy: policy
        )
    }

    /// The real handler behind the Dock Clearance row: persist, warn once, and the next layout
    /// pass (which reads the persisted value, as `AppDelegate` and the bridge do) stops trimming.
    func testPlacementSwitchPutsBoxesUnderTheDockAndWarnsOnce() throws {
        let defaults = ScratchDefaults()

        let before = workArea(DesktopDockClearance.policy(defaults: defaults))
        let outcome = DesktopPlacementSwitch(defaults: defaults)
            .apply(dockClearance: "allowUnderDock", overlap: "spread")

        XCTAssertEqual(outcome.warnings, [.behindDock])
        XCTAssertEqual(defaults.string(forKey: DesktopCanvasConfig.dockClearanceKey), "allowUnderDock")

        let policy = DesktopDockClearance.policy(defaults: defaults)
        let overlap = DesktopDockClearance.overlap(defaults: defaults)
        let after = workArea(policy)
        let underDock = CGRect(x: 200, y: 0, width: 320, height: 200)
        let coveredBefore = DesktopDockClearance.isCovered(underDock, screenFrame: screen, bands: [bottomBand])
        let forced = DesktopDockClearance.initialPlacement(
            existing: [], in: after, overlap: overlap, gap: 12, edgeMargin: 12
        )

        print("desktop action: apply(dockClearance: allowUnderDock) persisted=\(policy.rawValue) "
            + "warnings=\(outcome.warnings.count) copy=\"\(outcome.warnings.map(\.copy).joined(separator: " / "))\" "
            + "workBefore=\(Int(before.width))x\(Int(before.height)) workAfter=\(Int(after.width))x\(Int(after.height)) "
            + "published=\(outcome.publication.dockClearance)/\(outcome.publication.overlap) "
            + "boxAtBottomCoveredByBand=\(coveredBefore) "
            + "newBoxInside=\(after.contains(forced))")

        XCTAssertEqual(policy, .allowUnderDock)
        XCTAssertEqual(after, visible, "forced mode keeps the whole visible frame")
        XCTAssertEqual(before.height, visible.height - 74 - DesktopDockClearance.gap, accuracy: 0.001)
        XCTAssertTrue(coveredBefore, "a box at the bottom is behind the band once cleared to it")
        XCTAssertTrue(after.contains(forced), "a new box still lands inside the work area")
    }

    func testPlacementSwitchStacksInsideTheWorkAreaAndWarnsOnce() throws {
        let defaults = ScratchDefaults()

        let outcome = DesktopPlacementSwitch(defaults: defaults)
            .apply(dockClearance: "keepClear", overlap: "stack")
        XCTAssertEqual(outcome.warnings, [.overlapping])
        XCTAssertEqual(defaults.string(forKey: DesktopCanvasConfig.overlapKey), "stack")

        let area = workArea(DesktopDockClearance.policy(defaults: defaults))
        let overlap = DesktopDockClearance.overlap(defaults: defaults)
        let first = DesktopDockClearance.initialPlacement(
            existing: [], in: area, overlap: .spread, gap: 12, edgeMargin: 12
        )
        let spreadSecond = DesktopDockClearance.initialPlacement(
            existing: [first], in: area, overlap: .spread, gap: 12, edgeMargin: 12
        )
        let stackedSecond = DesktopDockClearance.initialPlacement(
            existing: [first], in: area, overlap: overlap, gap: 12, edgeMargin: 12
        )

        let overlapPairs = first.intersects(stackedSecond) ? 1 : 0
        let inside = [first, stackedSecond].filter { area.contains($0) }.count

        print("desktop action: apply(overlap: stack) persisted=\(overlap.rawValue) "
            + "warnings=\(outcome.warnings.count) copy=\"\(outcome.warnings.map(\.copy).joined(separator: " / "))\" "
            + "work=\(Int(area.width))x\(Int(area.height)) boxes=2 overlaps=\(overlapPairs) "
            + "inside=\(inside)/2 spreadSecondOverlaps=\(spreadSecond.intersects(first))")

        XCTAssertEqual(overlap, .stack)
        XCTAssertEqual(stackedSecond, first, "stacking drops every new box on the same origin")
        XCTAssertGreaterThan(overlapPairs, 0)
        XCTAssertEqual(inside, 2)
        XCTAssertFalse(spreadSecond.intersects(first), "spread still avoids the first box")
    }

    func testPlacementSwitchDoesNotWarnTwiceForTheSameMode() {
        let defaults = ScratchDefaults()
        let action = DesktopPlacementSwitch(defaults: defaults)

        let first = action.apply(dockClearance: "allowUnderDock", overlap: "stack")
        let second = action.apply(dockClearance: "allowUnderDock", overlap: "stack")

        print("desktop action: repeat apply warnings=\(first.warnings.count) then \(second.warnings.count)")
        XCTAssertEqual(first.warnings, [.behindDock, .overlapping])
        XCTAssertTrue(second.warnings.isEmpty, "re-selecting the active modes must stay silent")
    }

    /// The shared-state half: what the switch publishes survives the bridge file and comes back as
    /// the policy a relaunched app would run.
    func testPlacementSwitchPublicationRoundTripsThroughTheBridgeFile() throws {
        let defaults = ScratchDefaults()

        let outcome = DesktopPlacementSwitch(defaults: defaults)
            .apply(dockClearance: "allowUnderDock", overlap: "stack")
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            delegatedSurfaces: [],
            dockBands: [bottomBand],
            widgetLayout: outcome.publication
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        let read = try XCTUnwrap(file.read(KatiKatiBridgeState.self))

        let relaunched = defaults.relaunched()

        print("desktop action: published=\(read.widgetLayout.dockClearance)/\(read.widgetLayout.overlap) "
            + "reloaded=\(DesktopDockClearance.policy(defaults: relaunched).rawValue)"
            + "/\(DesktopDockClearance.overlap(defaults: relaunched).rawValue) "
            + "bands=\(read.dockBands.count)")

        XCTAssertEqual(read.widgetLayout, outcome.publication)
        XCTAssertEqual(DesktopDockClearance.policy(raw: read.widgetLayout.dockClearance), .allowUnderDock)
        XCTAssertEqual(DesktopDockClearance.overlap(raw: read.widgetLayout.overlap), .stack)
        XCTAssertEqual(DesktopDockClearance.policy(defaults: relaunched), .allowUnderDock)
        XCTAssertEqual(DesktopDockClearance.overlap(defaults: relaunched), .stack)
    }

    /// The toast text has one source: the warning enum. A test that pins the sentence and the
    /// catalog lookup together fails the moment either side is edited, so the copy the user reads
    /// cannot quietly diverge from the copy that is asserted.
    func testPlacementWarningCopyIsTheLocalizedSentence() {
        let expected: [DesktopPlacementSwitch.Warning: String] = [
            .behindDock: "Widgets can now sit behind Dock II",
            .overlapping: "Widgets may now overlap each other",
        ]

        for warning in DesktopPlacementSwitch.Warning.allCases {
            let pinned = expected[warning] ?? "<missing>"
            let catalog = String(localized: String.LocalizationValue(pinned))
            print("desktop action: warning copy=\"\(warning.copy)\" catalog=\"\(catalog)\" "
                + "symbol=\(warning.symbol)")
            XCTAssertEqual(warning.copy, pinned)
            XCTAssertEqual(catalog, pinned, "the catalog key is the English sentence itself")
        }
    }

    /// The real presenter, not a stand-in: the same `ShortcutToastPresenter` the app builds is put
    /// on the shipped presentation path, with rendering off so no window appears, and asked what it
    /// was told to show.
    @MainActor
    func testPlacementWarningReachesTheRealToastPresenter() {
        let presenter = ShortcutToastPresenter(renders: false)
        let action = DesktopPlacementSwitch(defaults: ScratchDefaults())

        let underDock = action.apply(dockClearance: "allowUnderDock", overlap: "spread")
        DesktopPlacementToast.present(underDock.warnings) { presenter.show($0, symbol: $1, seconds: $2) }
        XCTAssertEqual(presenter.presentationCount, 1)
        XCTAssertEqual(presenter.lastMessage, "Widgets can now sit behind Dock II")
        XCTAssertEqual(presenter.lastSymbol, "exclamationmark.triangle.fill")

        let stacked = action.apply(dockClearance: "allowUnderDock", overlap: "stack")
        DesktopPlacementToast.present(stacked.warnings) { presenter.show($0, symbol: $1, seconds: $2) }
        print("desktop action: real presenter toasts=\(presenter.presentationCount) "
            + "last=\"\(presenter.lastMessage ?? "nil")\" symbol=\(presenter.lastSymbol ?? "nil")")

        XCTAssertEqual(presenter.presentationCount, 2, "one warning toast per switch-on")
        XCTAssertEqual(presenter.lastMessage, "Widgets may now overlap each other")
        XCTAssertEqual(presenter.lastSymbol, "square.stack.3d.down.right.fill")
    }

    func testStateWrittenBeforePlacementExistedStillLoads() throws {
        let state = KatiKatiBridgeState(peer: peer(41, BridgeContract.katiKatiBundleID),
                                        delegatedSurfaces: [])
        let data = try JSONEncoder().encode(state)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        object.removeValue(forKey: "dockBands")
        object.removeValue(forKey: "widgetLayout")
        object.removeValue(forKey: "clearanceBands")
        object.removeValue(forKey: "weatherPreferences")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let read = try XCTUnwrap(JSONDecoder().decode(KatiKatiBridgeState.self, from: legacy))
        XCTAssertEqual(read.dockBands, [])
        XCTAssertEqual(read.widgetLayout, WidgetLayoutPublication())
        XCTAssertEqual(read.clearanceBands, [])
        XCTAssertNil(read.weatherPreferences)
    }

    func testClearanceBandsAndWeatherPreferencesRoundTrip() throws {
        let state = KatiKatiBridgeState(
            peer: peer(41, BridgeContract.katiKatiBundleID),
            clearanceBands: [
                ClearanceBand(displayUUID: "A1", surface: .sideDeck,
                              rect: BridgeRect(x: 0, y: 0, width: 420, height: 870), edge: "left",
                              updatedAt: 12),
                ClearanceBand(displayUUID: "A1", surface: .edgeBar,
                              rect: BridgeRect(x: 1390, y: 300, width: 50, height: 400), edge: "right",
                              autoHide: true, updatedAt: 13),
                ClearanceBand(displayUUID: "A1", surface: .desktopBox,
                              rect: BridgeRect(x: 80, y: 120, width: 300, height: 280),
                              identifier: "box-1", updatedAt: 14),
            ],
            weatherPreferences: WeatherPreferenceSync(
                cityName: "Nairobi", latitude: -1.29, longitude: 36.82,
                temperatureUnit: "celsius", windUnit: "kmh")
        )
        let file = BridgeFile(url: paths.katiKatiState)
        try file.write(state)
        let read = try XCTUnwrap(file.read(KatiKatiBridgeState.self))
        XCTAssertEqual(read, state)
        XCTAssertEqual(read.clearanceBands.map(\.surface), [.sideDeck, .edgeBar, .desktopBox])
        XCTAssertEqual(read.weatherPreferences?.cityName, "Nairobi")
    }

    func testFreshnessAndConnectionState() {
        let expected = BridgeContract.wijetiBundleID
        let alive: (Int32, String) -> Bool = { _, _ in true }
        let dead: (Int32, String) -> Bool = { _, _ in false }
        let now: TimeInterval = 1_000
        let fresh = peer(42, expected, at: now - 5)
        let stale = peer(42, expected, at: now - BridgeContract.staleAfter - 1)
        XCTAssertEqual(BridgePeer.connectionState(of: fresh, expectedBundleID: expected, isAlive: alive, now: now), .connected)
        XCTAssertEqual(BridgePeer.connectionState(of: stale, expectedBundleID: expected, isAlive: alive, now: now), .degraded)
        XCTAssertEqual(BridgePeer.connectionState(of: fresh, expectedBundleID: expected, isAlive: dead, now: now), .off)
        XCTAssertEqual(BridgePeer.connectionState(of: nil, expectedBundleID: expected, isAlive: alive, now: now), .off)
    }

    func testWijetiWeatherEditRoundTripAndNilClearing() throws {
        let file = BridgeFile(url: paths.wijetiState)
        var state = WijetiBridgeState(peer: peer(42, BridgeContract.wijetiBundleID))
        state.weatherPreferences = WeatherPreferenceSync(
            cityName: "Nairobi", latitude: -1.29, longitude: 36.82,
            temperatureUnit: "fahrenheit", windUnit: "mph", editedAt: 99
        )
        try file.write(state)
        XCTAssertEqual(try XCTUnwrap(file.read(WijetiBridgeState.self)).weatherPreferences,
                       state.weatherPreferences)
        state.weatherPreferences = nil
        try file.write(state)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as? [String: Any])
        XCTAssertTrue(raw["weatherPreferences"] is NSNull)
    }

    func testWijetiStateDecodesLuminanceAndLockFlagDefaults() throws {
        let file = BridgeFile(url: paths.wijetiState)
        try Data(#"{"schemaVersion":1}"#.utf8).write(to: file.url)
        let older = try XCTUnwrap(file.read(WijetiBridgeState.self))
        XCTAssertFalse(older.isScreenLocked)
        XCTAssertNil(older.wallpaper.luminance)

        let state = WijetiBridgeState(
            peer: peer(42, BridgeContract.wijetiBundleID),
            wallpaper: WallpaperPublication(mode: "both", accentHexes: ["#112233"], luminance: 0.42),
            isScreenLocked: true
        )
        try file.write(state)
        XCTAssertEqual(file.read(WijetiBridgeState.self), state)
    }
}
