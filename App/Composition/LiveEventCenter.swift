import AppKit
import Combine
import SwiftUI

// Phase 8b-4B — the Live Island's in-app event feed ("something just happened" toast).
//
// `LiveEventDetector` (Core, pure) decides *what* changed; this app-layer file decides *how* to tell
// the user. The owner split 8b-4's feed into two permission tiers — an in-app toast (no permission,
// default ON) and OS Notification Center banners (a TCC surface, opt-in, default OFF). This file is
// the first tier; the second lands in `LiveEventBannerPoster.swift` (8b-4C).
//
// Two design decisions worth the ink:
//
//  - **One centre for the whole app** (owned by `AppDelegate`). Each island keeps its own rendering
//    feed (8b-3), and on a multi-display setup there are N of those — so per-island event detection
//    would fire the same toast N times. The centre owns its own feed and runs the detector exactly
//    once, app-wide.
//  - **Event-driven, not polling.** It subscribes to the source controllers' `objectWillChange`
//    (`LiveActivityFeed.sourceChanges()`) rather than running a timer, so the feed costs zero idle
//    CPU (§4 idle-CPU gate). `objectWillChange` is *will*-change, so the value is read one run-loop
//    turn later via `.receive(on: DispatchQueue.main)`.
//
// The toast itself reuses the established `ShortcutToastPresenter` shape: a borderless,
// non-activating, click-through `NSPanel` that fades out on its own. `DOCK_LIVE_EVENTS=0` is the
// field rollback path and silences the toast without touching the island's own rendering.

/// Somewhere an event can be shown (8b-5). The dock registers the bottom toast; the notch registers
/// its own expansion in 8b-7. The centre never knows which concrete surface it is talking to.
@MainActor
protocol LiveEventSink: AnyObject {
    func show(_ event: LiveEvent)
}

extension LiveEventToastPresenter: LiveEventSink {}

extension LiveEvent {
    /// Timer completions and Focus phase/cycle transitions bypass Focus deferral immediately.
    var isCriticalForFocus: Bool {
        switch self {
        case .timerFinished, .focusPhaseChanged, .focusCycleCompleted:
            return true
        case .trackChanged, .stopwatchStopped, .countdownReachedToday, .clipboardCopied, .clipboardPasted, .downloadFinished, .notice:
            return false
        case .severeWeather, .alarmDue:
            return true
        }
    }
}

@MainActor
final class LiveEventCenter {
    static let shared = LiveEventCenter()

    private let feed: LiveActivityFeed
    private let toast = LiveEventToastPresenter.shared

    /// Registered surfaces. A surface with no sink is simply not usable (e.g. the notch before it exists).
    private var sinks: [LiveSurface: LiveEventSink] = [:]
    /// Per-surface "is this switched on right now" and the user's route, read at event time so a
    /// Settings change takes effect immediately. Defaults keep the pre-8b-5 behaviour (dock only).
    var isSurfaceEnabled: (LiveSurface) -> Bool = { $0 == .dock }
    var route: () -> LiveEventRoute = { .automatic }
    /// Opt-in OS banner tier (8b-4c). Default off; the poster also asks for permission lazily.
    var osBannersEnabled: () -> Bool = { false }
    private let banners = LiveEventBannerPoster()
    private var dispatcher = LiveEventDispatcher()

    /// The last snapshot, so the next change can be diffed against it. Seeded at `start()` with the
    /// *current* state, so the first event is the user's first action — not a burst of "events" for
    /// whatever happened to be running when the app launched.
    private var previous = LiveActivitySources.idle
    private var cancellables = Set<AnyCancellable>()

    /// `feed` is injected for tests. It is constructed **inside** the initializer rather than as a
    /// default argument: a default argument is evaluated in a nonisolated context, and
    /// `LiveActivityFeed` is `@MainActor`.
    init(feed: LiveActivityFeed? = nil) {
        self.feed = feed ?? LiveActivityFeed.shared
        sinks[.dock] = toast
    }

    /// Register (or replace) the sink for a surface. Used by the notch in 8b-7.
    func register(sink: LiveEventSink, for surface: LiveSurface) {
        sinks[surface] = sink
    }

    /// Begin observing. Idempotent (a second call is a no-op), so it is safe to call from launch.
    func start() {
        guard cancellables.isEmpty else { return }
        previous = feed.sources(at: Date())
        feed.sourceChanges()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.evaluate() }
            .store(in: &cancellables)
    }

    /// Diff the current sources against the last snapshot and surface what changed. Split out from
    /// `start()` so it can be driven directly (tests / a forced refresh).
    func evaluate() {
        let wasFocusRunning = previous.focusIsRunning
        let current = feed.sources(at: Date())
        let events = LiveEventDetector.events(from: previous, to: current)
        previous = current
        if events.contains(where: {
            switch $0 {
            case .timerFinished, .focusCycleCompleted: return true
            default: return false
            }
        }) { NotificationCenter.default.post(name: .dockTimerOrFocusCompleted, object: nil) }

        if wasFocusRunning && !current.focusIsRunning {
            let flushed = SurfaceTimeTravelCoordinator.shared.flushFocusQueue()
            if let summary = flushed.summary {
                toast.show(icon: "moon.zzz.fill", headline: summary, detail: nil)
            }
        }

        // The detector returns events most-alert-worthy first; the toast shows the top one only —
        // a second toast landing on top of the first is worse than dropping it.
        guard let event = events.first else { return }
        guard DebugSwitch.liveEvents.isEnabled() else { return }
        deliver(event, now: Date())
    }

    /// Route one event to the user's chosen surface(s): usable = registered + enabled, then
    /// `LiveSurfaceRouting` picks the target(s) (exactly one unless the user chose Both), and the
    /// deduper drops a repeat inside the cooldown. The OS banner (8b-4c) will hang off the same
    /// `shownOn` set.
    @discardableResult
    func deliver(_ event: LiveEvent, now: Date) -> Set<LiveSurface> {
        let presentation = LiveEventPresentation(event)
        let entry = NotchTimeTravelEntry(
            icon: presentation.symbol,
            title: presentation.headline,
            subtitle: presentation.detail,
            timestamp: now
        )
        let isFocusActive = feed.sources(at: now).focusIsRunning
        guard SurfaceTimeTravelCoordinator.shared.shouldDeliverImmediately(
            entry,
            isCritical: event.isCriticalForFocus,
            isFocusActive: isFocusActive
        ) else {
            return []
        }
        SurfaceTimeTravelCoordinator.shared.record(entry)
        let usable = Set(sinks.keys.filter { isSurfaceEnabled($0) })
        let plan = dispatcher.plan(for: event, route: route(), usable: usable, bannersEnabled: osBannersEnabled(), now: now)
        for surface in plan.surfaces { sinks[surface]?.show(event) }
        // Banner only as a fallback for "no in-app surface can show it" — never doubles a toast, and a
        // cooldown-dropped repeat of a shown event is not re-bannered.
        if plan.postBanner { banners.post(event) }
        return plan.surfaces
    }
}

// MARK: - The toast

/// NR-4b: app notification toasts now use the one measured below-notch toast surface
/// (`RestingToastPresenter`), so long localized copy wraps within the screen safe area instead of
/// being forced onto one line or widened without a cap.
@MainActor
final class LiveEventToastPresenter {
    static let shared = LiveEventToastPresenter()

    func show(_ event: LiveEvent) {
        let presentation = LiveEventPresentation(event)
        show(icon: presentation.symbol, headline: presentation.headline, detail: presentation.detail)
    }

    func show(icon: String, headline: String, detail: String?) {
        // A beat longer than the shortcut toast: these carry a headline plus a reading.
        RestingToastPresenter.shared.show(
            RestingToastContent(symbol: icon, title: headline, detail: detail),
            duration: 2.6
        )
    }
}
