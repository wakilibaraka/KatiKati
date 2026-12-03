import XCTest
@testable import KatiKati

final class PlayerPresentationTests: XCTestCase {
    private func state(
        title: String? = "Yellow",
        artist: String? = "Coldplay",
        album: String? = "Parachutes",
        appName: String? = "Music",
        duration: TimeInterval? = 267,
        isPlaying: Bool = true
    ) -> NowPlayingState {
        NowPlayingState(isPlaying: isPlaying, title: title, artist: artist, album: album,
                        bundleIdentifier: "com.apple.Music", appName: appName,
                        duration: duration, elapsed: 27, elapsedAsOf: Date(), rate: 1)
    }

    private func stats(_ state: NowPlayingState, elapsed: TimeInterval? = 27,
                       lyrics: LyricsLookupState = .synced, upNext: Int = 0) -> PlayerStats {
        PlayerStats.make(state: state, elapsed: elapsed, lyrics: lyrics, upNextCount: upNext)
    }

    func testUnknownVariantFallsBackToStandard() {
        XCTAssertEqual(PlayerVariant.stored("shelf"), .standard)
        XCTAssertEqual(PlayerVariant.stored(nil), .standard)
        XCTAssertEqual(PlayerVariant.stored("vinyl"), .vinyl)
        XCTAssertEqual(PlayerVariant.allCases.map(\.rawValue), ["standard", "vinyl", "coverShelf"])
    }

    func testPresentationPersistsAndSelects() {
        let suite = UserDefaults(suiteName: "PlayerPresentationTests")!
        suite.removePersistentDomain(forName: "PlayerPresentationTests")

        XCTAssertEqual(PlayerPresentation.load(defaults: suite), PlayerPresentation(variant: .standard))
        PlayerPresentation(variant: .vinyl).save(defaults: suite)
        XCTAssertEqual(PlayerPresentation.load(defaults: suite).variant, .vinyl)

        suite.set("nonsense", forKey: PlayerPresentation.defaultsKey)
        XCTAssertEqual(PlayerPresentation.load(defaults: suite).variant, .standard)
        XCTAssertEqual(PlayerPresentation(variant: .vinyl).selecting(.coverShelf).variant, .coverShelf)
        suite.removePersistentDomain(forName: "PlayerPresentationTests")
    }

    func testStatsCarryOnlyWhatThePlayerPublished() {
        let facts = stats(state(), upNext: 3)
        XCTAssertEqual(facts.title, "Yellow")
        XCTAssertEqual(facts.artist, "Coldplay")
        XCTAssertEqual(facts.album, "Parachutes")
        XCTAssertEqual(facts.sourceName, "Music")
        XCTAssertEqual(facts.duration, 267)
        XCTAssertEqual(facts.remaining, 240)
        XCTAssertTrue(facts.isPlaying)
        XCTAssertEqual(facts.lyrics, .synced)
        XCTAssertEqual(facts.upNextCount, 3)
        XCTAssertTrue(facts.hasUpNext)
        XCTAssertTrue(facts.hasTrack)
    }

    func testRemainingClampsAndNeedsADuration() {
        XCTAssertEqual(stats(state(), elapsed: 400).remaining, 0)
        XCTAssertEqual(stats(state(), elapsed: nil).remaining, 267)
        XCTAssertEqual(stats(state(duration: nil)).remaining, nil)
        XCTAssertEqual(stats(state(duration: 0)).remaining, nil)
        XCTAssertEqual(stats(state(), elapsed: -10).remaining, 267)
    }

    func testBlankMetadataIsNotATrackAndIsDropped() {
        let facts = stats(state(title: "   ", album: "  ", appName: ""))
        XCTAssertFalse(facts.hasTrack)
        XCTAssertNil(facts.album)
        XCTAssertNil(facts.sourceName)
    }

    func testUpNextCountIsNeverNegative() {
        XCTAssertEqual(stats(state(), upNext: -4).upNextCount, 0)
        XCTAssertFalse(stats(state(), upNext: 0).hasUpNext)
    }

    func testLyricsAndPlaybackStateAreCarried() {
        XCTAssertEqual(stats(state(isPlaying: false), lyrics: .unsynced).lyrics, .unsynced)
        XCTAssertFalse(stats(state(isPlaying: false)).isPlaying)
        XCTAssertEqual(stats(state(), lyrics: .notFound).lyrics, .notFound)
    }
}
