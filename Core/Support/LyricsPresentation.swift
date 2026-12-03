import Foundation

/// Phase 7.2 — how the notch's music surfaces present synced lyrics, and how the listener's own timing
/// offset is applied before a line is looked up.
///
/// Pure: it reads no clock and no defaults unless asked, so every mode/offset rule is unit-tested. The
/// provider opt-in (`LyricsTrack.enabledKey`) stays the consent gate; this only decides what a surface
/// draws once lyrics are allowed and already cached.
enum LyricsViewMode: String, CaseIterable, Identifiable, Sendable {
    /// No lyric text; the card is exactly the shipped player.
    case off
    /// Title/artist plus the two-line window beside the scrubber (the shipped layout).
    case songAndLyric
    /// The lyric window takes the title block's place, one line larger.
    case lyricOnly
    /// The whole page: the player row on top, the full list scrolling under it.
    case expanded

    var id: String { rawValue }

    /// Unknown stored values fall back to `off`, so a downgrade cannot turn lyric text on by accident.
    static func stored(_ raw: String?) -> LyricsViewMode {
        raw.flatMap(LyricsViewMode.init(rawValue:)) ?? .off
    }
}

struct LyricsPresentation: Equatable, Sendable {
    static let modeKey = "com.katikati.lyrics.viewMode"
    static let offsetKey = "com.katikati.lyrics.offset"

    /// Half-second steps, ±10 s: enough for a bad provider offset, small enough to stay precise.
    static let offsetStep: Double = 0.5
    static let offsetRange: ClosedRange<Double> = -10...10

    var mode: LyricsViewMode
    var offset: Double

    init(mode: LyricsViewMode = .off, offset: Double = 0) {
        self.mode = mode
        self.offset = Self.clamp(offset)
    }

    static func clamp(_ offset: Double) -> Double {
        guard offset.isFinite else { return 0 }
        let stepped = (offset / offsetStep).rounded() * offsetStep
        return min(offsetRange.upperBound, max(offsetRange.lowerBound, stepped))
    }

    var showsLyrics: Bool { mode != .off }

    /// Where to look the lyrics up: the player's elapsed time shifted by the listener's offset. Never
    /// negative, so the first line is not skipped by a large negative offset.
    func adjusted(_ elapsed: TimeInterval) -> TimeInterval {
        guard elapsed.isFinite else { return 0 }
        return max(0, elapsed + offset)
    }

    func shifted(bySteps steps: Int) -> LyricsPresentation {
        LyricsPresentation(mode: mode, offset: offset + Double(steps) * Self.offsetStep)
    }

    func withMode(_ mode: LyricsViewMode) -> LyricsPresentation {
        LyricsPresentation(mode: mode, offset: offset)
    }

    /// The active line at the adjusted time, or `nil` before the first line when there is nothing to sing.
    func activeLine(in lines: [LyricsLine], at elapsed: TimeInterval) -> LyricsLine? {
        let time = adjusted(elapsed)
        guard !lines.isEmpty, time >= 0 else { return nil }
        var current: LyricsLine?
        for line in lines {
            if line.time <= time + 0.15 {
                current = line
            } else {
                break
            }
        }
        return current ?? lines.first
    }

    /// The sliding window the card draws, centered on the adjusted active line.
    func window(in lines: [LyricsLine], at elapsed: TimeInterval, size: Int = 2) -> [LyricsLine] {
        LyricTimelineMatcher.window(in: lines, at: adjusted(elapsed), windowSize: size)
    }

    static func load(defaults: UserDefaults = .standard) -> LyricsPresentation {
        LyricsPresentation(
            mode: LyricsViewMode.stored(defaults.string(forKey: modeKey)),
            offset: defaults.object(forKey: offsetKey) as? Double ?? 0
        )
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: Self.modeKey)
        defaults.set(offset, forKey: Self.offsetKey)
    }
}
