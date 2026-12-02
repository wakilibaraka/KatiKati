import CoreGraphics
import XCTest
@testable import KatiKati

final class FunNotchGridLayoutTests: XCTestCase {
    func testDefaultGridHasBothRowsAndAFullWidthFirstRow() {
        let grid = FunNotchGrid.default
        XCTAssertEqual(grid.tiles(inRow: 0).count, 3)
        XCTAssertEqual(grid.tiles(inRow: 1).count, 3)

        let widths = FunNotchGrid.widths(forRow: grid.tiles(inRow: 0), available: 400)
        XCTAssertEqual(widths.count, 3)
        XCTAssertEqual(widths.reduce(0) { $0 + $1.width }, 400, accuracy: 0.5)
        // nowPlaying(6) : calendar(3) : mirror(2) — the music tile is the widest.
        XCTAssertGreaterThan(widths[0].width, widths[1].width)
        XCTAssertGreaterThan(widths[1].width, widths[2].width)
    }

    func testWidthsAbsorbRoundingIntoTheLastTile() {
        let tiles = [
            FunNotchTile(kind: .clipboard, row: 0, span: 3),
            FunNotchTile(kind: .battery, row: 0, span: 3),
            FunNotchTile(kind: .wifi, row: 0, span: 3),
        ]
        let widths = FunNotchGrid.widths(forRow: tiles, available: 100)
        XCTAssertEqual(widths.last?.width ?? 0, 100 - (widths[0].width + widths[1].width), accuracy: 0.0001)
    }

    func testCodecRoundTripsAndRejectsUnknownKinds() {
        let grid = FunNotchGrid.default
        let decoded = FunNotchGrid(encoded: grid.encoded)
        XCTAssertEqual(decoded.tiles.map(\.kind), grid.tiles.map(\.kind))
        XCTAssertEqual(decoded.tiles.map(\.span), grid.tiles.map(\.span))

        // A record with an unknown kind is dropped, and an empty result falls back
        // to the shipped grid rather than an empty notch.
        let garbage = "notAWidget\u{1F}0\u{1F}2\u{1F}"
        XCTAssertTrue(FunNotchGrid(encoded: garbage).tiles.count > 0)
        XCTAssertEqual(FunNotchGrid(encoded: "").tiles.map(\.kind), FunNotchGrid.default.tiles.map(\.kind))
    }

    func testTileDecodeClampsRowAndSpan() {
        let tile = FunNotchTile.decode("nowPlaying\u{1F}9\u{1F}0\u{1F}")
        XCTAssertEqual(tile?.row, 1)
        XCTAssertEqual(tile?.span, FunNotchTileKind.nowPlaying.minimumSpan)
        XCTAssertEqual(tile?.kind, .nowPlaying)
        XCTAssertNil(FunNotchTile.decode("nope\u{1F}0\u{1F}2"))
    }

    func testResizeNeverGoesBelowMinimumSpan() {
        let grid = FunNotchGrid.default
        guard let mirror = grid.tiles.first(where: { $0.kind == .mirror }) else { return XCTFail("no mirror tile") }
        let shrunk = grid.resized(tileID: mirror.id, toSpan: 0)
        let result = shrunk.tiles.first { $0.id == mirror.id }
        XCTAssertEqual(result?.span, FunNotchTileKind.mirror.minimumSpan)
    }

    func testResizeClampsToTheRow() {
        let grid = FunNotchGrid.default
        guard let system = grid.tiles.first(where: { $0.kind == .systemStats }) else { return XCTFail("no system tile") }
        let grown = grid.resized(tileID: system.id, toSpan: 99)
        // Row 1 is 2 + 2 + 2; the other two tiles keep their minimum of 1 each.
        XCTAssertEqual(grown.tiles.first { $0.id == system.id }?.span, 5)
    }

    func testContextPriorityAndMeetingWindow() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var state = FunNotchContextState(isPlaying: true, isCharging: true, isFocusActive: true,
                                         nextMeetingStart: now.addingTimeInterval(300),
                                         nextMeetingEnd: now.addingTimeInterval(1_200),
                                         now: now)
        let all: Set<FunNotchLayoutCase> = Set(FunNotchLayoutCase.allCases)
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: all), .meetingSoon)

        // A meeting beats music; without a meeting customised, focus beats media.
        let withoutMeeting = all.subtracting([.meetingSoon])
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: withoutMeeting), .focusActive)
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: [.mediaPlaying, .charging]), .mediaPlaying)
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: [.charging]), .charging)
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: []), .standard)

        // Meeting window: inside the 10-minute lead…
        XCTAssertTrue(FunNotchContextResolver.meetingIsImminent(state))
        // …but not an hour before it.
        state.nextMeetingStart = now.addingTimeInterval(3_600)
        XCTAssertFalse(FunNotchContextResolver.meetingIsImminent(state))
        // A meeting that ended over an hour ago no longer counts.
        state.nextMeetingStart = now.addingTimeInterval(-7_200)
        state.nextMeetingEnd = now.addingTimeInterval(-4_000)
        XCTAssertFalse(FunNotchContextResolver.meetingIsImminent(state))
        // No meeting at all.
        state.nextMeetingStart = nil
        XCTAssertFalse(FunNotchContextResolver.meetingIsImminent(state))
    }

    func testContextPrefersTheMostSpecificSatisfiedCase() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let state = FunNotchContextState(isPlaying: false, isCharging: true, isFocusActive: false, now: now)
        XCTAssertEqual(FunNotchContextResolver.active(state: state, customised: Set(FunNotchLayoutCase.allCases)), .charging)
        XCTAssertEqual(FunNotchContextResolver.active(state: .idle, customised: Set(FunNotchLayoutCase.allCases)), .standard)
    }

    func testContextStoreRoundTrips() {
        let contexts: [FunNotchLayoutCase: FunNotchGrid] = [
            .mediaPlaying: .starter(for: .mediaPlaying),
            .charging: .default,
        ]
        let decoded = FunNotchLayoutStore.decodeContexts(FunNotchLayoutStore.encode(contexts: contexts))
        XCTAssertEqual(decoded.keys.sorted { $0.rawValue < $1.rawValue }, contexts.keys.sorted { $0.rawValue < $1.rawValue })
        XCTAssertEqual(decoded[.mediaPlaying]?.tiles.map(\.kind), contexts[.mediaPlaying]?.tiles.map(\.kind))
        XCTAssertTrue(FunNotchLayoutStore.decodeContexts("").isEmpty)
    }

    func testEveryKindDeclaresASpanItCanActuallyShowAt() {
        for kind in FunNotchTileKind.allCases {
            XCTAssertLessThanOrEqual(kind.minimumSpan, kind.defaultSpan, kind.rawValue)
            XCTAssertGreaterThan(kind.defaultSpan, 0, kind.rawValue)
            XCTAssertFalse(kind.title.isEmpty, kind.rawValue)
        }
        XCTAssertTrue(FunNotchTileKind.openApp.allowsDuplicates)
        XCTAssertFalse(FunNotchTileKind.nowPlaying.allowsDuplicates)
    }
}
