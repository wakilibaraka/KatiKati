import Foundation

// FunNotch preset — the one dial behind the countdown, the stopwatch and its laps
// (`Sources/Managers/TimerManager.swift` + the dial in `Sources/Views/FocusView.swift`,
// `JoshuaT1105/FunNotch`, GPL-3.0; see NOTICE).
//
// The session is a value type so the ticking, the lap list and the angle→minutes
// mapping are unit-tested. Minutes snapped round the dial reuse KatiKati's
// `PomodoroScrubberMath` rather than a second copy of the same rounding rule.

enum FunNotchDialMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case countdown, stopwatch

    var id: String { rawValue }

    var title: String {
        switch self {
        case .countdown: return String(localized: "Countdown")
        case .stopwatch: return String(localized: "Stopwatch")
        }
    }
}

struct FunNotchLap: Equatable, Sendable, Identifiable {
    let index: Int
    /// Time since the previous lap.
    let split: TimeInterval
    /// Time since the session started.
    let cumulative: TimeInterval

    var id: Int { index }
}

struct FunNotchDialSession: Equatable, Sendable {
    var mode: FunNotchDialMode = .countdown
    var total: Int = 25 * 60
    var remaining: Int = 25 * 60
    var accumulated: TimeInterval = 0
    var startedAt: Date?
    var laps: [FunNotchLap] = []

    static let minimumMinutes = 5
    static let maximumMinutes = 60

    var isRunning: Bool { startedAt != nil }

    /// 0 at the start, 1 when the dial has come all the way round.
    var progress: Double {
        guard total > 0 else { return 0 }
        if mode == .stopwatch { return 0 }
        return min(max(1 - Double(remaining) / Double(total), 0), 1)
    }

    var isFinished: Bool { mode == .countdown && remaining == 0 }

    mutating func setMinutes(_ minutes: Int) {
        let snapped = PomodoroScrubberMath.snap(min(max(minutes, Self.minimumMinutes), Self.maximumMinutes))
        total = snapped * 60
        remaining = total
        accumulated = 0
        startedAt = nil
        laps = []
    }

    mutating func start(at date: Date) {
        guard startedAt == nil else { return }
        startedAt = date
    }

    /// Stop the clock and fold the elapsed run into the stored total.
    mutating func pause(at date: Date) {
        guard let started = startedAt else { return }
        accumulated += max(0, date.timeIntervalSince(started))
        startedAt = nil
        if mode == .countdown {
            remaining = max(0, total - Int(accumulated.rounded(.down)))
        }
    }

    mutating func toggle(at date: Date) {
        isRunning ? pause(at: date) : start(at: date)
    }

    mutating func reset() {
        accumulated = 0
        startedAt = nil
        laps = []
        remaining = mode == .countdown ? total : 0
        if mode == .stopwatch { total = 0 }
    }

    func elapsed(at date: Date) -> TimeInterval {
        guard let started = startedAt else { return accumulated }
        return accumulated + max(0, date.timeIntervalSince(started))
    }

    mutating func lap(at date: Date) {
        guard mode == .stopwatch, isRunning else { return }
        let cumulative = elapsed(at: date)
        let previous = laps.last?.cumulative ?? 0
        laps.append(FunNotchLap(index: laps.count + 1,
                                split: max(0, cumulative - previous),
                                cumulative: cumulative))
    }

    /// The countdown's remaining seconds right now — reading the clock, not a timer.
    func remainingSeconds(at date: Date) -> Int {
        switch mode {
        case .stopwatch:
            return Int(elapsed(at: date).rounded(.down))
        case .countdown:
            guard isRunning else { return remaining }
            return max(0, total - Int(elapsed(at: date).rounded(.down)))
        }
    }

    func label(at date: Date) -> String {
        switch mode {
        case .countdown: return Self.clockLabel(seconds: remainingSeconds(at: date))
        case .stopwatch: return Self.stopwatchLabel(seconds: elapsed(at: date))
        }
    }

    /// "25:00" / "1:05:00".
    static func clockLabel(seconds: Int) -> String {
        let total = max(0, seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// "0:07.42" — hundredths, like a stopwatch.
    static func stopwatchLabel(seconds: TimeInterval) -> String {
        let hundredths = Int((max(0, seconds) * 100).rounded(.down))
        let m = hundredths / 6000, s = (hundredths / 100) % 60, cs = hundredths % 100
        return String(format: "%d:%02d.%02d", m, s, cs)
    }
}

enum FunNotchDialMath {
    /// A drag round the dial maps to a whole number of minutes. The dial starts at
    /// twelve o'clock and sweeps clockwise; 0.5 of a turn is half the range.
    static func minutes(forTurn turn: Double,
                        range: ClosedRange<Int> = FunNotchDialSession.minimumMinutes...FunNotchDialSession.maximumMinutes) -> Int {
        let clamped = min(max(turn, 0), 1)
        let span = Double(range.upperBound - range.lowerBound)
        let raw = Double(range.lowerBound) + clamped * span
        return min(max(Int(raw.rounded()), range.lowerBound), range.upperBound)
    }

    /// Where the dial's hand points for a running countdown, 0…1 clockwise.
    static func turn(remaining: Int, total: Int) -> Double {
        guard total > 0 else { return 0 }
        return min(max(Double(total - remaining) / Double(total), 0), 1)
    }

    /// The slowest a dial may tick. A closed or hidden notch never reaches this.
    static let tickInterval: TimeInterval = 0.1
}
