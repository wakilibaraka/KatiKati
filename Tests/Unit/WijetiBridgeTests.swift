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
        XCTAssertNil(redacted.nowPlaying?.title)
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
}
