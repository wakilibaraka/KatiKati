import Foundation

/// Phase 9.1 — how much of today has gone, on the same calendar the rest of the app uses.
///
/// Tenfold's "day progress" is clock arithmetic, not a tracked statistic, so it needs no provider and no
/// account: the interval comes from `Calendar.dateInterval(of: .day:)`, which also gives the right
/// length on a 23- or 25-hour daylight-saving day. Pure: the caller passes `now`, so the view can drive
/// it from its own tick and tests are deterministic.
struct DayProgress: Equatable, Sendable {
    let start: Date
    let end: Date
    let now: Date

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// Clamped to the day, so a clock that jumps past midnight reads 100 %, never more.
    var elapsed: TimeInterval {
        min(max(0, now.timeIntervalSince(start)), duration)
    }

    var remaining: TimeInterval { max(0, duration - elapsed) }

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    /// Whole percent, rounded down so "100%" only appears once the day really is over.
    var percent: Int { Int((fraction * 100).rounded(.down)) }

    var isComplete: Bool { remaining <= 0 }

    static func make(now: Date = Date(), calendar: Calendar = .current) -> DayProgress {
        if let day = calendar.dateInterval(of: .day, for: now) {
            return DayProgress(start: day.start, end: day.end, now: now)
        }
        // A calendar with no day granularity is not a real configuration; fall back to a 24-hour span
        // starting at the current midnight-ish offset so the row can still render.
        let start = calendar.startOfDay(for: now)
        return DayProgress(start: start, end: start.addingTimeInterval(86_400), now: now)
    }
}
