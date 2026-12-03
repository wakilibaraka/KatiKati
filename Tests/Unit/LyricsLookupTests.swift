import XCTest
@testable import KatiKati

final class LyricsLookupTests: XCTestCase {
    private let recording = LyricsRecording(NowPlayingState(
        isPlaying: true, title: "Song", artist: "Artist", album: "Album", duration: 180
    ))!

    private func data(_ json: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
    }

    func testFourOhFourIsANoLyricsAnswer() {
        let result = LyricsLookup.classify(status: 404, data: Data(), recording: recording)
        XCTAssertEqual(result, .notFound)
    }

    func testServerAndTransportFailuresAreUnavailable() {
        XCTAssertEqual(LyricsLookup.classify(status: 500, data: Data(), recording: recording), .unavailable)
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: Data("nope".utf8), recording: recording), .unavailable)
    }

    func testSyncedLinesWinWhenTheyParse() {
        let body = data(["syncedLyrics": "[00:01.00]One\n[00:03.50]Two", "plainLyrics": "ignored", "duration": 182])
        let result = LyricsLookup.classify(status: 200, data: body, recording: recording)
        XCTAssertEqual(result.state, .synced)
        XCTAssertEqual(result.lines.map(\.text), ["One", "Two"])
    }

    func testUnparseableSyncedFallsBackToPlain() {
        let body = data(["syncedLyrics": "not lrc", "plainLyrics": "First line\nSecond line"])
        let result = LyricsLookup.classify(status: 200, data: body, recording: recording)
        XCTAssertEqual(result.state, .unsynced)
        XCTAssertEqual(result.lines.map(\.text), ["First line"])
        XCTAssertEqual(result.lines.first?.time, 0)
    }

    func testEmptyPayloadIsNotFound() {
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: data([:]), recording: recording), .notFound)
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: data(["syncedLyrics": "", "plainLyrics": "  "]), recording: recording), .notFound)
    }

    func testDifferentRecordingsDoNotShareTheCache() {
        let other = LyricsRecording(NowPlayingState(
            isPlaying: false, title: "Song", artist: "Artist", album: "Live", duration: 180
        ))
        XCTAssertNotEqual(recording, other)
        let query = recording.requestURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems
        XCTAssertEqual(query?.first { $0.name == "duration" }?.value, "180")
    }

    func testWrongVersionOrDurationIsRejected() {
        for metadata: [String: Any] in [["albumName": "Live", "duration": 180], ["duration": 183]] {
            let body = data(metadata.merging(["syncedLyrics": "[00:01.00]One"]) { first, _ in first })
            XCTAssertEqual(LyricsLookup.classify(status: 200, data: body, recording: recording), .notFound)
        }
    }

    func testMissingDurationNeverEnablesTimedLyrics() {
        let body = data(["syncedLyrics": "[00:01.00]One", "plainLyrics": "One"])
        XCTAssertEqual(LyricsLookup.classify(status: 200, data: body, recording: recording).state, .unsynced)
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
