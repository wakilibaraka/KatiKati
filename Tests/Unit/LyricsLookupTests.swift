import XCTest
@testable import KatiKati

final class LyricsLookupTests: XCTestCase {
    private func data(_ json: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    }

    func testFourOhFourIsANoLyricsAnswer() {
        let result = LyricsLookup.classify(status: 404, data: Data())
        XCTAssertEqual(result, .notFound)
    }

    func testServerAndTransportFailuresAreUnavailable() {
        XCTAssertEqual(LyricsLookup.classify(status: 500, data: Data()), .unavailable)
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: Data("nope".utf8)), .unavailable)
    }

    func testSyncedLinesWinWhenTheyParse() {
        let body = data(["syncedLyrics": "[00:01.00]One\n[00:03.50]Two", "plainLyrics": "ignored"])
        let result = LyricsLookup.classify(status: 200, data: body)
        XCTAssertEqual(result.state, .synced)
        XCTAssertEqual(result.lines.map(\.text), ["One", "Two"])
    }

    func testUnparseableSyncedFallsBackToPlain() {
        let body = data(["syncedLyrics": "not lrc", "plainLyrics": "First line\nSecond line"])
        let result = LyricsLookup.classify(status: 200, data: body)
        XCTAssertEqual(result.state, .unsynced)
        XCTAssertEqual(result.lines.map(\.text), ["First line"])
        XCTAssertEqual(result.lines.first?.time, 0)
    }

    func testEmptyPayloadIsNotFound() {
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: data([:])), .notFound)
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: data(["syncedLyrics": "", "plainLyrics": "  "])), .notFound)
    }

    func testOnlySyncedAndUnsyncedCarryLines() {
        XCTAssertTrue(LyricsLookupState.synced.hasLines)
        XCTAssertTrue(LyricsLookupState.unsynced.hasLines)
        XCTAssertFalse(LyricsLookupState.idle.hasLines)
        XCTAssertFalse(LyricsLookupState.searching.hasLines)
        XCTAssertFalse(LyricsLookupState.notFound.hasLines)
        XCTAssertFalse(LyricsLookupState.unavailable.hasLines)
    }
}
