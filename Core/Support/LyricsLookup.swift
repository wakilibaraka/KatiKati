import Foundation

/// Phase 7.1 — what a lyric lookup actually returned, so a surface can say "searching", "no lyrics" and
/// "unavailable" instead of showing the same empty card for all three.
///
/// Pure: the network call lives in `LyricsStore`; this only classifies its response, which is the part
/// worth testing without a provider. Provider consent still gates every call.
enum LyricsLookupState: Equatable, Sendable {
    case idle
    case searching
    /// Timed lines the player can follow.
    case synced
    /// Plain text the provider had no timing for; the card shows it as one line rather than pretending
    /// to follow the song.
    case unsynced
    /// The provider answered and has nothing for this recording.
    case notFound
    /// Transport, HTTP or payload failure — the next play or track change may succeed.
    case unavailable

    var hasLines: Bool { self == .synced || self == .unsynced }
}

struct LyricsLookupResult: Equatable, Sendable {
    let lines: [LyricsLine]
    let state: LyricsLookupState

    static let searching = LyricsLookupResult(lines: [], state: .searching)
    static let unavailable = LyricsLookupResult(lines: [], state: .unavailable)
    static let notFound = LyricsLookupResult(lines: [], state: .notFound)
    static let unsynced = LyricsLookupResult(lines: [], state: .unsynced)
}

enum LyricsLookup {
    /// Classify one `lrclib.net/api/get` response. A 404 is a real answer ("no lyrics"), any other
    /// non-200 or unreadable body is a failure, and a synced payload whose LRC does not parse counts as
    /// unsynced/absent instead of claiming timed lyrics it cannot follow.
    static func classify(status: Int, data: Data) -> LyricsLookupResult {
        if status == 404 { return .notFound }
        guard status == 200 else { return .unavailable }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unavailable
        }
        if let synced = json["syncedLyrics"] as? String, !synced.isEmpty {
            let parsed = LyricsTrack.parseLRC(synced)
            if !parsed.isEmpty { return LyricsLookupResult(lines: parsed, state: .synced) }
        }
        let plain = (json["plainLyrics"] as? String) ?? ""
        let first = plain.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !first.isEmpty {
            return LyricsLookupResult(lines: [LyricsLine(time: 0, text: first)], state: .unsynced)
        }
        return .notFound
    }
}
