import Foundation

// Phase 8b-4 (part A) — the pure "what just happened?" engine behind the Live Island's event feed.
//
// `LiveActivityPolicy` answers "what is the island showing *now*"; this answers "what *changed* since
// the last tick, and is it worth telling the user about". It compares two consecutive source
// snapshots (`LiveActivitySources` — the same value type the 1 Hz feed already builds) and returns the
// typed events that fired.
//
// Pure and total: no UI, no AppKit, no `UNUserNotificationCenter`, no clock reads, no timers. Identical
// inputs always yield `[]`. That keeps every transition rule unit-testable and lets the app layer
// decide *how* to surface an event — an in-app island toast by default (8b-4 part B), an opt-in OS
// banner later (8b-4 part C). Because it is pure it is dual-compiled into the app + test targets,
// exactly like `LiveActivityPolicy.swift` / `LiveActivitySources.swift`.
//
// Deliberately deferred (they need sources the island does not have yet — see HYBRID_PLAN §8b-B):
// Reminder/Alarm due and Weather severe alert. They slot in as extra `LiveEvent` cases when those
// sources land; nothing here needs to change shape to accept them.

/// Actions a live-event toast may offer (8.3). Reply is only present when the adapter proves it.
enum LiveEventAction: Equatable, Sendable {
    case open
    case dismiss
    case reply
    case provider(String)
}

/// Lock/sleep policy for 8.3: visible action work is cancelled while locked.
enum LiveEventLockPolicy {
    static func cancelsWork(locked: Bool) -> Bool { locked }
}

/// Presentation urgency for 8.2. Ordered from least to most intrusive.
enum LiveEventUrgency: Int, Comparable, Sendable {
    case quiet = 0
    case routine = 1
    case adjustment = 2
    case attention = 3

    static func < (lhs: LiveEventUrgency, rhs: LiveEventUrgency) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The presentation style for this urgency: quiet pill/ear, short inline peek, interactive HUD,
    /// or actionable banner card.
    var presentationTier: LiveEventPresentationTier {
        switch self {
        case .quiet: return .pill
        case .routine: return .peek
        case .adjustment: return .hud
        case .attention: return .banner
        }
    }

    /// Toasts and pills never steal keyboard focus, even at attention level (8.2).
    var stealsFocus: Bool { false }
}

/// Presentation style for an event, from least to most intrusive (8.2).
enum LiveEventPresentationTier: Int, Comparable, Sendable {
    case pill = 0
    case peek = 1
    case hud = 2
    case banner = 3

    static func < (lhs: LiveEventPresentationTier, rhs: LiveEventPresentationTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A live event worth surfacing on the island. Data only: the UI maps each kind to a localized string
/// + SF Symbol, and the OS-banner tier maps a subset to a `UNNotificationRequest`.
enum LiveEvent: Equatable, Sendable {
    /// The playing track's identity changed (or music started with a track).
    case trackChanged(title: String?, artist: String?)
    /// The focus/pomodoro phase turned over (focus→break, break→focus).
    case focusPhaseChanged(phase: LiveFocusPhase)
    /// A focus session was banked (the cycle counter advanced).
    case focusCycleCompleted(completedInCycle: Int)
    /// A countdown timer ran out.
    case timerFinished(total: Int)
    /// The stopwatch was stopped.
    case stopwatchStopped(elapsed: TimeInterval)
    /// The soonest upcoming event arrived at "today".
    case countdownReachedToday(label: String)
    /// A text copy was recorded (Phase 22c; delivered directly, not by the detector diff).
    case clipboardCopied(preview: String, linkCleaned: Bool = false)
    /// A clipboard paste occurred (in-app or Cmd+V; delivered directly).
    case clipboardPasted(preview: String)
    /// A browser download finished (Phase 34e; delivered directly by `DownloadsMonitor`, not by the diff).
    case downloadFinished(name: String?)
    case severeWeather(kind: String)
    case alarmDue(label: String)
    /// A Phase 36 daily-helper notice (Caps Lock, battery…); delivered directly by `DailyHelpersService`.
    case notice(LiveNoticeKind, detail: String?)

    /// Verified provider action for 8.3: a provider-specific action (e.g. reveal a download,
    /// open weather) that is safe to offer without further verification.
    var verifiedProviderAction: String? {
        switch self {
        case .downloadFinished: return String(localized: "Downloads")
        case .severeWeather: return String(localized: "Weather")
        default: return nil
        }
    }

    /// Action gate for 8.3: Open and Dismiss are always available; in-place reply is only offered
    /// when the adapter proves a reply affordance; provider actions only when verified.
    enum ActionGate {
        static func availableActions(hasReplyAffordance: Bool, hasVerifiedProviderAction: Bool,
                                    providerName: String? = nil) -> [LiveEventAction] {
            var actions: [LiveEventAction] = [.open, .dismiss]
            if hasReplyAffordance { actions.append(.reply) }
            if hasVerifiedProviderAction, let name = providerName { actions.append(.provider(name)) }
            return actions
        }
    }

    /// Privacy gate for 8.3: message bodies and private paths are hidden while the screen is locked.
    enum Redaction {
        /// Returns nil when locked so the caller omits the body entirely.
        static func body(_ text: String?, locked: Bool) -> String? {
            guard !locked else { return nil }
            return text
        }
        /// Keeps only the last path component while locked, so a private folder name is not shown.
        static func path(_ path: String, locked: Bool) -> String {
            guard locked else { return path }
            return (path as NSString).lastPathComponent
        }
    }

    /// Presentation urgency for 8.2: ongoing status is a quiet pill, routine changes are a short
    /// inline peek, adjustments are an interactive HUD when opted in, and attention-required items
    /// are an actionable banner card.
    var urgency: LiveEventUrgency {
        switch self {
        case .focusCycleCompleted, .stopwatchStopped, .clipboardCopied, .clipboardPasted:
            return .quiet
        case .trackChanged, .focusPhaseChanged, .countdownReachedToday, .downloadFinished:
            return .routine
        case .notice:
            return .adjustment
        case .timerFinished, .severeWeather, .alarmDue:
            return .attention
        }
    }

    /// A stable identifier for the event kind, independent of its payload. Used for dedupe keys
    /// and for logging without recording the payload (privacy). Source-qualified IDs land with 8.1.
    var stableID: String {
        switch self {
        case .trackChanged: return "track.changed"
        case .focusPhaseChanged: return "focus.phaseChanged"
        case .focusCycleCompleted: return "focus.cycleCompleted"
        case .timerFinished: return "timer.finished"
        case .stopwatchStopped: return "stopwatch.stopped"
        case .countdownReachedToday: return "countdown.today"
        case .clipboardCopied: return "clipboard.copied"
        case .clipboardPasted: return "clipboard.pasted"
        case .downloadFinished: return "download.finished"
        case .severeWeather: return "weather.severe"
        case .alarmDue: return "alarm.due"
        case .notice(let kind, _): return "notice.\(kind)"
        }
    }
}

enum LiveEventDetector {
    /// Events that fired between `previous` and `current`, most-alert-worthy first (so a UI that can
    /// only show one toast at a time shows the important one).
    static func events(from previous: LiveActivitySources, to current: LiveActivitySources) -> [LiveEvent] {
        var out: [LiveEvent] = []

        if let finished = timerFinished(from: previous, to: current) { out.append(finished) }
        if let phase = focusPhaseChanged(from: previous, to: current) { out.append(phase) }
        if let cycle = focusCycleCompleted(from: previous, to: current) { out.append(cycle) }
        if let stopped = stopwatchStopped(from: previous, to: current) { out.append(stopped) }
        if let reached = countdownReachedToday(from: previous, to: current) { out.append(reached) }
        if let track = trackChanged(from: previous, to: current) { out.append(track) }

        return out
    }

    // MARK: - Rules (one function each; every boundary is unit-tested)

    /// A timer that was running and is no longer running (and actually had a length) has finished. A
    /// zero-length timer is not an event (there is no "timer" to finish).
    private static func timerFinished(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard previous.timerIsRunning, !current.timerIsRunning else { return nil }
        let total = current.timerTotal > 0 ? current.timerTotal : previous.timerTotal
        guard total > 0 else { return nil }
        return .timerFinished(total: total)
    }

    /// The phase turned over while the session stayed running. A `nil` on either side is a start/stop,
    /// not a turnover — announcing "focus" the moment a session begins is noise, not news. Phases are
    /// compared through the island's own enum so this stays independent of `FocusTimerModel.Phase`'s
    /// conformance.
    private static func focusPhaseChanged(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard let before = previous.focusPhase, let after = current.focusPhase else { return nil }
        guard current.focusIsRunning else { return nil }
        let beforeBridged = LiveFocusPhase(phase: before)
        let afterBridged = LiveFocusPhase(phase: after)
        guard beforeBridged != afterBridged else { return nil }
        return .focusPhaseChanged(phase: afterBridged)
    }

    /// The completed-in-cycle counter advanced (a session was banked). Fires once with the new count,
    /// even if the counter jumped by more than one.
    private static func focusCycleCompleted(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard current.focusCompletedInCycle > previous.focusCompletedInCycle else { return nil }
        return .focusCycleCompleted(completedInCycle: current.focusCompletedInCycle)
    }

    /// The stopwatch was running and is no longer running. Elapsed is read from `current` (it freezes
    /// when the stopwatch stops).
    private static func stopwatchStopped(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard previous.stopwatchIsRunning, !current.stopwatchIsRunning else { return nil }
        return .stopwatchStopped(elapsed: current.stopwatchElapsed)
    }

    /// The soonest upcoming event arrived at "today" (`0` days). Fires on the tick it becomes today, or
    /// when a *different* event that is already today becomes the soonest — but not again on every
    /// subsequent tick, so a day-long event does not re-announce itself all day.
    private static func countdownReachedToday(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard current.countdownDaysRemaining == 0, let label = current.countdownLabel else { return nil }
        let alreadyAnnounced = previous.countdownDaysRemaining == 0 && previous.countdownLabel == label
        guard !alreadyAnnounced else { return nil }
        return .countdownReachedToday(label: label)
    }

    /// The playing track's identity changed. Starting music with a track counts as a change (the
    /// previous identity is `nil`), so "now playing" is announced once; pausing and resuming the *same*
    /// track is not a change, and a truly empty track (no title and no artist) is not announced.
    private static func trackChanged(from previous: LiveActivitySources, to current: LiveActivitySources) -> LiveEvent? {
        guard current.musicIsPlaying else { return nil }
        guard current.musicTitle != nil || current.musicArtist != nil else { return nil }
        let changed = previous.musicTitle != current.musicTitle || previous.musicArtist != current.musicArtist
        guard changed else { return nil }
        return .trackChanged(title: current.musicTitle, artist: current.musicArtist)
    }
}
