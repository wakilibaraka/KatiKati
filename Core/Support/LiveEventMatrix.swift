import Foundation

// Phase 8.4 — the fixture matrix behind the Live Island's event behaviour.
//
// The routing, dedupe, banner-fallback and detection rules are each tested in their own file
// (`LiveSurfaceRoutingTests`, `LiveEventDetector`'s rules). What was missing was one matrix that drives
// every *kind* of event the tree can produce through the real decisions and records, per row, which
// surface showed it, whether the cooldown swallowed a repeat, and where the tree has no source at all.
//
// Pure and total: no UI, no clock reads (each step carries its offset), no permissions. The app uses the
// same `LiveEventDetector` → `LiveSurfaceRouting` → `LiveEventDispatcher` functions, so a green row is
// evidence about the shipped path rather than about a copy of it.

/// One input to a matrix step.
enum LiveMatrixStep: Sendable {
    /// Two source snapshots, diffed by the real detector (track, timer, focus, stopwatch, countdown).
    case detection(previous: LiveActivitySources, current: LiveActivitySources)
    /// An event the app delivers directly (`LiveEventCenter.deliver`), bypassing the diff.
    case delivery(LiveEvent)
}

/// What the matrix expects for one step: the detector's output and the routing decision for the first
/// event (the toast shows only the most alert-worthy one).
struct LiveMatrixExpectation: Equatable, Sendable {
    var events: [LiveEvent] = []
    var surfaces: Set<LiveSurface> = []
    var postBanner = false
}

struct LiveMatrixCase: Sendable {
    let id: String
    let label: String
    /// The user's route and the surfaces usable at that moment.
    let route: LiveEventRoute
    let usable: Set<LiveSurface>
    let bannersEnabled: Bool
    /// Seconds after the case starts, the input, and what must happen.
    let steps: [(offset: TimeInterval, input: LiveMatrixStep, expectation: LiveMatrixExpectation)]
}

struct LiveMatrixResult: Equatable, Sendable {
    let id: String
    let label: String
    let passed: Bool
    let failures: [String]
}

enum LiveEventMatrix {
    static let start = Date(timeIntervalSince1970: 1_000_000)

    /// A capability the plan's 8.4 asks about that this tree cannot produce. Named rather than faked;
    /// the receipt quotes these.
    static let gaps: [String] = [
        "volume and brightness: rendered by the HUD (`HUDLevel`), not as `LiveEvent`s, so they are not routed by this matrix",
        "mirrored notification reply capability: no adapter exposes a reply affordance, so there is no event to drive (8.3)",
        "action lifetime: live toasts have no acknowledge/expire API; only the cooldown and the poster's own fade",
        "accessibility announcement and pointer pass-through: asserted once for the toast panel, not per event kind",
        "HUD-only external placement: there is no HUD surface in the routing model, so it cannot be driven by this matrix; needs an external display and input to verify (8.4)",
    ]

    static let cases: [LiveMatrixCase] = [
        trackChangeCase,
        timerCase,
        focusCase,
        countdownCase,
        clipboardBothSurfacesCase,
        clipboardBannerFallbackCase,
        routedOffCase,
        downloadCase,
    ]

    private static let idle = LiveActivitySources.idle

    private static func playing(_ title: String, _ artist: String) -> LiveActivitySources {
        var sources = idle
        sources.musicIsPlaying = true
        sources.musicTitle = title
        sources.musicArtist = artist
        return sources
    }

    // Track: detected once, delivered to the notch, repeat inside the cooldown dropped, later allowed.
    private static let trackChangeCase = LiveMatrixCase(
        id: "track",
        label: "Track change → notch once, repeat inside cooldown dropped",
        route: .automatic,
        usable: [.notch, .dock],
        bannersEnabled: false,
        steps: [
            (0, .detection(previous: idle, current: playing("Yellow", "Coldplay")),
             .init(events: [.trackChanged(title: "Yellow", artist: "Coldplay")], surfaces: [.notch])),
            (1, .delivery(.trackChanged(title: "Yellow", artist: "Coldplay")),
             .init(surfaces: [])),
            (6, .delivery(.trackChanged(title: "Yellow", artist: "Coldplay")),
             .init(surfaces: [.notch])),
        ]
    )

    // Timer: the most alert-worthy event wins when several fire at once, and it is critical for Focus.
    private static let timerCase = LiveMatrixCase(
        id: "timer",
        label: "Timer finished → first in detector order and delivered while Focus runs",
        route: .automatic,
        usable: [.notch],
        bannersEnabled: false,
        steps: [
            (0, .detection(previous: {
                var s = playing("Yellow", "Coldplay")
                s.timerIsRunning = true
                s.timerTotal = 60
                s.focusPhase = .focus
                s.focusIsRunning = true
                return s
            }(), current: {
                var s = idle
                s.focusPhase = .shortBreak
                s.focusIsRunning = true
                return s
            }()), .init(events: [.timerFinished(total: 60), .focusPhaseChanged(phase: .shortBreak)],
                        surfaces: [.notch])),
        ]
    )

    // Focus: a phase turnover and a banked cycle are separate events with separate dedupe keys.
    private static let focusCase = LiveMatrixCase(
        id: "focus",
        label: "Focus phase and banked cycle are independent events",
        route: .dock,
        usable: [.notch, .dock],
        bannersEnabled: false,
        steps: [
            (0, .delivery(.focusPhaseChanged(phase: .shortBreak)), .init(surfaces: [.dock])),
            (1, .delivery(.focusCycleCompleted(completedInCycle: 2)), .init(surfaces: [.dock])),
            (2, .delivery(.focusPhaseChanged(phase: .shortBreak)), .init(surfaces: [])),
        ]
    )

    // Countdown: the day it becomes "today" is one event, not one per tick.
    private static let countdownCase = LiveMatrixCase(
        id: "countdown",
        label: "Countdown reaches today once, not on every tick",
        route: .automatic,
        usable: [.notch, .dock],
        bannersEnabled: false,
        steps: [
            (0, .detection(previous: {
                var s = idle
                s.countdownLabel = "Launch"
                s.countdownDaysRemaining = 1
                return s
            }(), current: {
                var s = idle
                s.countdownLabel = "Launch"
                s.countdownDaysRemaining = 0
                return s
            }()), .init(events: [.countdownReachedToday(label: "Launch")], surfaces: [.notch])),
            (1, .detection(previous: {
                var s = idle
                s.countdownLabel = "Launch"
                s.countdownDaysRemaining = 0
                return s
            }(), current: {
                var s = idle
                s.countdownLabel = "Launch"
                s.countdownDaysRemaining = 0
                return s
            }()), .init(events: [])),
        ]
    )

    // Clipboard: an explicitly opted-in "Both" is the only case that shows twice.
    private static let clipboardBothSurfacesCase = LiveMatrixCase(
        id: "clipboard-both",
        label: "Clipboard copy on Both → both surfaces, never a banner",
        route: .both,
        usable: [.notch, .dock],
        bannersEnabled: true,
        steps: [
            (0, .delivery(.clipboardCopied(preview: "Fixture text", linkCleaned: false)),
             .init(surfaces: [.notch, .dock])),
            (2, .delivery(.clipboardCopied(preview: "Fixture text", linkCleaned: false)), .init(surfaces: [])),
        ]
    )

    // No in-app surface: the opt-in banner is the only fallback, and only once per cooldown.
    private static let clipboardBannerFallbackCase = LiveMatrixCase(
        id: "clipboard-banner",
        label: "No usable surface → opt-in banner once, repeat swallowed",
        route: .automatic,
        usable: [],
        bannersEnabled: true,
        steps: [
            (0, .delivery(.clipboardPasted(preview: "Fixture text")),
             .init(surfaces: [], postBanner: true)),
            (2, .delivery(.clipboardPasted(preview: "Fixture text")), .init(surfaces: [])),
        ]
    )

    // Routed off: nothing anywhere, and the cooldown is not burned for a later real delivery.
    private static let routedOffCase = LiveMatrixCase(
        id: "off",
        label: "Events off → nowhere, and no cooldown is consumed",
        route: .off,
        usable: [.notch, .dock],
        bannersEnabled: true,
        steps: [
            (0, .delivery(.timerFinished(total: 300)), .init(surfaces: [], postBanner: false)),
            (1, .delivery(.timerFinished(total: 300)), .init(surfaces: [], postBanner: false)),
        ]
    )

    private static let downloadCase = LiveMatrixCase(
        id: "download",
        label: "Download finished → dock surface when the notch is absent",
        route: .automatic,
        usable: [.dock],
        bannersEnabled: false,
        steps: [
            (0, .delivery(.downloadFinished(name: "fixture.zip")), .init(surfaces: [.dock])),
        ]
    )

    /// Evaluate every case through the shipped decision functions.
    static func run(_ list: [LiveMatrixCase] = LiveEventMatrix.cases) -> [LiveMatrixResult] {
        list.map { testCase in
            var failures: [String] = []
            var dispatcher = LiveEventDispatcher()

            for (index, step) in testCase.steps.enumerated() {
                let now = start.addingTimeInterval(step.offset)
                let event: LiveEvent?

                if case let .detection(previous, current) = step.input {
                    let events = LiveEventDetector.events(from: previous, to: current)
                    if events != step.expectation.events {
                        failures.append("step \(index): events \(events) ≠ \(step.expectation.events)")
                        continue
                    }
                    event = events.first
                } else if case let .delivery(delivered) = step.input {
                    event = delivered
                } else {
                    event = nil
                }

                guard let event else { continue }
                let plan = dispatcher.plan(
                    for: event,
                    route: testCase.route,
                    usable: testCase.usable,
                    bannersEnabled: testCase.bannersEnabled,
                    now: now
                )
                if plan.surfaces != step.expectation.surfaces {
                    failures.append("step \(index): surfaces \(plan.surfaces) ≠ \(step.expectation.surfaces)")
                }
                if plan.postBanner != step.expectation.postBanner {
                    failures.append("step \(index): banner \(plan.postBanner) ≠ \(step.expectation.postBanner)")
                }
            }

            return LiveMatrixResult(id: testCase.id, label: testCase.label, passed: failures.isEmpty, failures: failures)
        }
    }

    /// Cross-preset comparison: the same inputs routed under `.automatic` (notch if usable, else dock)
    /// versus an explicit `.dock` route. A row that differs is where the preset's route changes
    /// which surface shows the event.
    struct PresetComparison: Equatable, Sendable {
        let id: String
        let automatic: Set<LiveSurface>
        let dock: Set<LiveSurface>
        var differs: Bool { automatic != dock }
    }

    /// Surfaces a case shows across all of its steps, under its own route.
    static func surfacesShown(for testCase: LiveMatrixCase) -> Set<LiveSurface> {
        var dispatcher = LiveEventDispatcher()
        var shown = Set<LiveSurface>()
        for step in testCase.steps {
            let now = start.addingTimeInterval(step.offset)
            let event: LiveEvent?
            if case let .detection(previous, current) = step.input {
                event = LiveEventDetector.events(from: previous, to: current).first
            } else if case let .delivery(delivered) = step.input {
                event = delivered
            } else {
                event = nil
            }
            guard let event else { continue }
            let plan = dispatcher.plan(
                for: event,
                route: testCase.route,
                usable: testCase.usable,
                bannersEnabled: testCase.bannersEnabled,
                now: now
            )
            shown.formUnion(plan.surfaces)
        }
        return shown
    }

    static func crossPresetComparison() -> [PresetComparison] {
        cases.map { testCase in
            let automaticCase = LiveMatrixCase(
                id: testCase.id, label: testCase.label, route: .automatic,
                usable: testCase.usable, bannersEnabled: testCase.bannersEnabled, steps: testCase.steps)
            let dockCase = LiveMatrixCase(
                id: testCase.id, label: testCase.label, route: .dock,
                usable: testCase.usable, bannersEnabled: testCase.bannersEnabled, steps: testCase.steps)
            return PresetComparison(
                id: testCase.id,
                automatic: surfacesShown(for: automaticCase),
                dock: surfacesShown(for: dockCase))
        }
    }

    /// A compact, redacted table for the receipt and for `--verify` output.
    static func summary(_ results: [LiveMatrixResult] = run()) -> String {
        let rows = results.map { "\($0.passed ? "PASS" : "FAIL")  \($0.id)" }
        return (rows + ["\(results.filter(\.passed).count)/\(results.count) cases passed"]).joined(separator: "\n")
    }
}
