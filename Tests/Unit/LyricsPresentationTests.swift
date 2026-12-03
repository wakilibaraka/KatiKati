import XCTest
@testable import KatiKati

final class LyricsPresentationTests: XCTestCase {
    private func lines() -> [LyricsLine] {
        [
            LyricsLine(time: 0, text: "One"),
            LyricsLine(time: 10, text: "Two"),
            LyricsLine(time: 20, text: "Three"),
        ]
    }

    func testUnknownStoredModeFallsBackToOff() {
        XCTAssertEqual(LyricsViewMode.stored("fullPage"), .off)
        XCTAssertEqual(LyricsViewMode.stored(nil), .off)
        XCTAssertEqual(LyricsViewMode.stored("expanded"), .expanded)
    }

    func testOffShowsNoLyricsAndOtherModesDo() {
        XCTAssertFalse(LyricsPresentation(mode: .off).showsLyrics)
        XCTAssertTrue(LyricsPresentation(mode: .songAndLyric).showsLyrics)
        XCTAssertTrue(LyricsPresentation(mode: .lyricOnly).showsLyrics)
        XCTAssertTrue(LyricsPresentation(mode: .expanded).showsLyrics)
    }

    func testOffsetIsClampedAndStepped() {
        XCTAssertEqual(LyricsPresentation(offset: 42).offset, LyricsPresentation.offsetRange.upperBound)
        XCTAssertEqual(LyricsPresentation(offset: -42).offset, LyricsPresentation.offsetRange.lowerBound)
        XCTAssertEqual(LyricsPresentation(offset: .nan).offset, 0)
        XCTAssertEqual(LyricsPresentation(offset: 1.2).offset, 1.0)
    }

    func testShiftStepsByHalfSecondsAndClamps() {
        let base = LyricsPresentation(mode: .lyricOnly)
        XCTAssertEqual(base.shifted(bySteps: 1).offset, 0.5)
        XCTAssertEqual(base.shifted(bySteps: -2).offset, -1)
        XCTAssertEqual(base.shifted(bySteps: 1_000).offset, LyricsPresentation.offsetRange.upperBound)
        XCTAssertEqual(base.shifted(bySteps: -1_000).offset, LyricsPresentation.offsetRange.lowerBound)
        XCTAssertEqual(base.shifted(bySteps: 1).mode, .lyricOnly)
    }

    func testAdjustedTimeNeverGoesNegative() {
        let presentation = LyricsPresentation(offset: -5)
        XCTAssertEqual(presentation.adjusted(2), 0)
        XCTAssertEqual(LyricsPresentation(offset: 2).adjusted(8), 10)
        XCTAssertEqual(presentation.adjusted(.nan), 0)
    }

    func testOffsetMovesTheActiveLine() {
        let onTime = LyricsPresentation(mode: .songAndLyric)
        XCTAssertEqual(onTime.activeLine(in: lines(), at: 9)?.text, "One")

        let late = LyricsPresentation(mode: .songAndLyric, offset: 2)
        XCTAssertEqual(late.activeLine(in: lines(), at: 9)?.text, "Two")
        XCTAssertEqual(late.window(in: lines(), at: 9).map(\.text), ["One", "Two"])

        let early = LyricsPresentation(mode: .songAndLyric, offset: -2)
        XCTAssertEqual(early.activeLine(in: lines(), at: 9)?.text, "One")
    }

    func testEmptyLinesHaveNoActiveLine() {
        XCTAssertNil(LyricsPresentation(mode: .lyricOnly).activeLine(in: [], at: 5))
    }

    func testPersistenceRoundTripsAndIgnoresGarbage() {
        let suite = UserDefaults(suiteName: "LyricsPresentationTests")!
        suite.removePersistentDomain(forName: "LyricsPresentationTests")

        LyricsPresentation(mode: .expanded, offset: 1.5).save(defaults: suite)
        XCTAssertEqual(LyricsPresentation.load(defaults: suite), LyricsPresentation(mode: .expanded, offset: 1.5))

        suite.set("not-a-mode", forKey: LyricsPresentation.modeKey)
        suite.set(99.0, forKey: LyricsPresentation.offsetKey)
        XCTAssertEqual(LyricsPresentation.load(defaults: suite), LyricsPresentation(mode: .off, offset: 10))
        suite.removePersistentDomain(forName: "LyricsPresentationTests")
    }
}
