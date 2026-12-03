import Foundation

/// Phase 7.3 — the player card's visual variants and the real facts it may state.
///
/// Pure: the view reads `NowPlayingState` and the shared queue fetcher and passes what it has here;
/// nothing in this file invents a play count, a library or a second data source. The queue itself is
/// `MusicQueueFetcher`, which reads Spotify's queue when signed in or Music's current playlist, and is
/// empty for every other player — so "up next" is only ever drawn when it is known.
enum PlayerVariant: String, CaseIterable, Identifiable, Sendable {
    /// The shipped card: rounded cover, text block, progress, transport.
    case standard
    /// The cover as a record: round, grooved, turning only while the track plays.
    case vinyl
    /// The cover behind the whole card, with the upcoming queue listed under the player.
    case coverShelf

    var id: String { rawValue }

    /// Unknown stored values fall back to the shipped card.
    static func stored(_ raw: String?) -> PlayerVariant {
        raw.flatMap(PlayerVariant.init(rawValue:)) ?? .standard
    }
}

struct PlayerPresentation: Equatable, Sendable {
    static let defaultsKey = "com.katikati.player.variant"

    var variant: PlayerVariant

    init(variant: PlayerVariant = .standard) {
        self.variant = variant
    }

    func selecting(_ variant: PlayerVariant) -> PlayerPresentation {
        PlayerPresentation(variant: variant)
    }

    static func load(defaults: UserDefaults = .standard) -> PlayerPresentation {
        PlayerPresentation(variant: .stored(defaults.string(forKey: defaultsKey)))
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(variant.rawValue, forKey: Self.defaultsKey)
    }
}

/// What the card can say without guessing: the track's own metadata, its live position, which app owns
/// playback, whether synced lyrics resolved, and how many entries the shared fetcher actually returned.
struct PlayerStats: Equatable, Sendable {
    let title: String?
    let artist: String?
    let album: String?
    let sourceName: String?
    let duration: TimeInterval?
    let elapsed: TimeInterval?
    let isPlaying: Bool
    let lyrics: LyricsLookupState
    let upNextCount: Int

    static func make(
        state: NowPlayingState,
        elapsed: TimeInterval?,
        lyrics: LyricsLookupState,
        upNextCount: Int
    ) -> PlayerStats {
        PlayerStats(
            title: state.title?.trimmingCharacters(in: .whitespacesAndNewlines),
            artist: state.artist?.trimmingCharacters(in: .whitespacesAndNewlines),
            album: clean(state.album),
            sourceName: clean(state.appName),
            duration: state.duration,
            elapsed: elapsed,
            isPlaying: state.isPlaying,
            lyrics: lyrics,
            upNextCount: max(0, upNextCount)
        )
    }

    /// Trimmed text, or `nil` when there was nothing but whitespace.
    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    var hasTrack: Bool {
        guard let title else { return false }
        return !title.isEmpty
    }

    /// Seconds left, clamped at zero. `nil` when the player publishes no duration (a live stream).
    var remaining: TimeInterval? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        let position = (elapsed?.isFinite == true) ? max(0, elapsed ?? 0) : 0
        return max(0, duration - position)
    }

    var hasUpNext: Bool { upNextCount > 0 }
}
