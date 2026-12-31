import XCTest
@testable import KatiKati

// Phase 8b-5 — tests for the pure notch/dock event router. The whole routing matrix, the dedupe
// cooldown and the OS-banner rule are pinned here: no UI, no clock, no permissions.

final class LiveSurfaceRoutingTests: XCTestCase {
    private let both: Set<LiveSurface> = [.dock, .notch]

    // MARK: - targets

    func testAutomaticPrefersNotchWhenUsable() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .automatic, usable: both), [.notch])
    }

    func testAutomaticFallsBackToDockWithoutNotch() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .automatic, usable: [.dock]), [.dock])
    }

    func testExplicitNotchAndDockHonouredWhenBothUsable() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .notch, usable: both), [.notch])
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .dock, usable: both), [.dock])
    }

    /// A chosen surface that is disabled / hidden / absent falls through — never doubled, never lost.
    func testChosenSurfaceUnusableFallsThroughToTheOther() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .notch, usable: [.dock]), [.dock])
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .dock, usable: [.notch]), [.notch])
    }

    func testBothIsExplicitOptInAndLimitedToUsable() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .both, usable: both), both)
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .both, usable: [.dock]), [.dock])
    }

    func testOffAndNothingUsableDeliverNowhere() {
        XCTAssertEqual(LiveSurfaceRouting.targets(route: .off, usable: both), [])
        for route in LiveEventRoute.allCases {
            XCTAssertEqual(LiveSurfaceRouting.targets(route: route, usable: []), [])
        }
    }

    /// Only `.both` may ever produce two targets.
    func testNonBothRoutesNeverDuplicate() {
        for route in LiveEventRoute.allCases where route != .both {
            XCTAssertLessThanOrEqual(LiveSurfaceRouting.targets(route: route, usable: both).count, 1, "\(route)")
        }
    }

    // MARK: - OS banner

    func testBannerOnlyWhenNoInAppSurfaceShowedIt() {
        XCTAssertTrue(LiveSurfaceRouting.shouldPostOSBanner(bannersEnabled: true, route: .automatic, shownOn: []))
        XCTAssertFalse(LiveSurfaceRouting.shouldPostOSBanner(bannersEnabled: true, route: .automatic, shownOn: [.notch]))
    }

    func testBannerOffByDefaultSettingAndWhenEventsOff() {
        XCTAssertFalse(LiveSurfaceRouting.shouldPostOSBanner(bannersEnabled: false, route: .automatic, shownOn: []))
        XCTAssertFalse(LiveSurfaceRouting.shouldPostOSBanner(bannersEnabled: true, route: .off, shownOn: []))
    }

    // MARK: - dedupe

    func testRepeatInsideCooldownIsDropped() {
        var d = LiveEventDeduper(cooldown: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(d.shouldDeliver(.timerFinished(total: 60), now: t0))
        XCTAssertFalse(d.shouldDeliver(.timerFinished(total: 60), now: t0.addingTimeInterval(4.9)))
    }

    func testRepeatAfterCooldownIsDelivered() {
        var d = LiveEventDeduper(cooldown: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(d.shouldDeliver(.timerFinished(total: 60), now: t0))
        XCTAssertTrue(d.shouldDeliver(.timerFinished(total: 60), now: t0.addingTimeInterval(5)))
    }

    func testDifferentEventsAreIndependent() {
        var d = LiveEventDeduper(cooldown: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(d.shouldDeliver(.timerFinished(total: 60), now: t0))
        XCTAssertTrue(d.shouldDeliver(.stopwatchStopped(elapsed: 3), now: t0))
        XCTAssertTrue(d.shouldDeliver(.focusPhaseChanged(phase: .focus), now: t0))
        XCTAssertTrue(d.shouldDeliver(.focusPhaseChanged(phase: .shortBreak), now: t0))
    }

    /// Payload that makes it a different event (the track) is part of the key; payload that does not
    /// (the stopwatch's elapsed time) is not.
    func testKeyIncludesIdentityNotIncidentalPayload() {
        var d = LiveEventDeduper(cooldown: 5)
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(d.shouldDeliver(.trackChanged(title: "A", artist: "X"), now: t0))
        XCTAssertTrue(d.shouldDeliver(.trackChanged(title: "B", artist: "X"), now: t0))
        XCTAssertTrue(d.shouldDeliver(.stopwatchStopped(elapsed: 3), now: t0))
        XCTAssertFalse(d.shouldDeliver(.stopwatchStopped(elapsed: 99), now: t0.addingTimeInterval(1)))
    }

    // MARK: - dispatcher (what LiveEventCenter delegates to)

    private let event = LiveEvent.timerFinished(total: 60)
    private let t0 = Date(timeIntervalSince1970: 5_000)

    func testDispatcherShowsOnOneSurfaceByDefault() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.targets(for: event, route: .automatic, usable: both, now: t0), [.notch])
    }

    func testDispatcherBothIsTheOnlyWayToShowTwice() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.targets(for: event, route: .both, usable: both, now: t0), both)
    }

    func testDispatcherDropsRepeatInsideCooldownAndAllowsLater() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.targets(for: event, route: .dock, usable: both, now: t0), [.dock])
        XCTAssertEqual(d.targets(for: event, route: .dock, usable: both, now: t0.addingTimeInterval(1)), [])
        XCTAssertEqual(d.targets(for: event, route: .dock, usable: both, now: t0.addingTimeInterval(6)), [.dock])
    }

    /// A routed-off or unusable event must not burn the cooldown for a later, real delivery.
    func testDispatcherOffDoesNotConsumeCooldown() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.targets(for: event, route: .off, usable: both, now: t0), [])
        XCTAssertEqual(d.targets(for: event, route: .automatic, usable: [], now: t0), [])
        XCTAssertEqual(d.targets(for: event, route: .automatic, usable: [.dock], now: t0.addingTimeInterval(1)), [.dock])
    }

    // MARK: - shared feed tick gate

    func testTickGateIsRefcountedAcrossSurfaces() {
        var g = LiveTickGate()
        XCTAssertFalse(g.isActive)
        XCTAssertTrue(g.retain(), "first surface starts the tick")
        XCTAssertFalse(g.retain(), "second surface shares it")
        XCTAssertFalse(g.release(), "one surface still needs the tick")
        XCTAssertTrue(g.isActive)
        XCTAssertTrue(g.release(), "last surface stops the tick")
        XCTAssertFalse(g.isActive)
        XCTAssertFalse(g.release(), "extra release is ignored")
        XCTAssertEqual(g.users, 0)
        XCTAssertTrue(g.retain(), "can start again after a full stop")
    }

    // MARK: - OS banner fallback

    func testBannerPostedOnlyWhenNoInAppSurfaceUsable() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.plan(for: event, route: .automatic, usable: [], bannersEnabled: true, now: t0), .init(surfaces: [], postBanner: true))
    }

    func testBannerNeverAccompaniesAnInAppToast() {
        var d = LiveEventDispatcher()
        XCTAssertEqual(d.plan(for: event, route: .automatic, usable: both, bannersEnabled: true, now: t0), .init(surfaces: [.notch], postBanner: false))
    }

    /// The in-app repeat inside cooldown must not leak out as a banner.
    func testInAppRepeatIsNotRebannered() {
        var d = LiveEventDispatcher()
        _ = d.plan(for: event, route: .dock, usable: both, bannersEnabled: true, now: t0)
        XCTAssertEqual(d.plan(for: event, route: .dock, usable: both, bannersEnabled: true, now: t0.addingTimeInterval(1)), .init(surfaces: [], postBanner: false))
    }

    func testBannerOptInOffAndRoutedOffNeverPost() {
        var d = LiveEventDispatcher()
        XCTAssertFalse(d.plan(for: event, route: .automatic, usable: [], bannersEnabled: false, now: t0).postBanner)
        XCTAssertFalse(d.plan(for: event, route: .off, usable: [], bannersEnabled: true, now: t0).postBanner)
    }

    func testBannerRepeatInsideCooldownDropped() {
        var d = LiveEventDispatcher()
        XCTAssertTrue(d.plan(for: event, route: .automatic, usable: [], bannersEnabled: true, now: t0).postBanner)
        XCTAssertFalse(d.plan(for: event, route: .automatic, usable: [], bannersEnabled: true, now: t0.addingTimeInterval(2)).postBanner)
    }

    @MainActor
    func testSurfaceTimeTravelCoordinatorScrubsAndDefersFocus() {
        let coord = SurfaceTimeTravelCoordinator()
        coord.record(NotchTimeTravelEntry(icon: "bell", title: "Download Complete"))
        coord.record(NotchTimeTravelEntry(icon: "doc.on.clipboard", title: "Copied Snippet"))

        let first = coord.scrub(deltaY: 1, hasPreciseDeltas: false)
        XCTAssertEqual(first?.entry.title, "Copied Snippet")
        XCTAssertEqual(first?.index, 2)
        XCTAssertEqual(coord.activePreview?.index, 2)

        let second = coord.scrub(deltaY: 1, hasPreciseDeltas: false)
        XCTAssertEqual(second?.entry.title, "Download Complete")
        XCTAssertEqual(second?.index, 1)

        // Focus mode holds non-critical events and flushes into Time Travel buffer afterwards.
        XCTAssertFalse(coord.shouldDeliverImmediately(
            NotchTimeTravelEntry(icon: "arrow.down.circle", title: "Model Ready"),
            isCritical: false,
            isFocusActive: true
        ))
        XCTAssertTrue(coord.shouldDeliverImmediately(
            NotchTimeTravelEntry(icon: "timer", title: "Time's up"),
            isCritical: true,
            isFocusActive: true
        ))
        let flushed = coord.flushFocusQueue()
        XCTAssertEqual(flushed.items.map(\.title), ["Model Ready"])
        XCTAssertEqual(coord.buffer.entries.last?.title, "Model Ready")
    }

    func testLiveHUDArbitratorPriorityCoalescingAcknowledgeAndExpiry() {
        var bus = LiveHUDArbitrator(maxRecords: 4)
        let t0 = Date(timeIntervalSince1970: 1_000)

        let clip = LiveHUDRecord(
            id: "clipboard|hello", priority: .clipboard, title: "Copied",
            subtitle: "hello", icon: "doc.on.clipboard", level: nil,
            createdAt: t0, expiresAt: t0.addingTimeInterval(3.5), requiresAcknowledgement: false
        )
        let vol = LiveHUDRecord(
            id: "hud.volume", priority: .hardwareHUD, title: "Volume",
            subtitle: nil, icon: "speaker.wave.2", level: 0.4,
            createdAt: t0.addingTimeInterval(0.2), expiresAt: t0.addingTimeInterval(1.7), requiresAcknowledgement: false
        )
        let alert = LiveHUDRecord(
            id: "ai.alert.1", priority: .criticalAlert, title: "Quota Exhausted",
            subtitle: "Codex", icon: "exclamationmark.triangle", level: nil,
            createdAt: t0.addingTimeInterval(0.4), expiresAt: nil, requiresAcknowledgement: true
        )

        XCTAssertEqual(bus.upsert(clip, now: t0)?.id, "clipboard|hello")
        XCTAssertEqual(bus.upsert(vol, now: t0.addingTimeInterval(0.2))?.id, "hud.volume")
        // Coalesce volume in place (no duplicate record).
        let vol2 = LiveHUDRecord(
            id: "hud.volume", priority: .hardwareHUD, title: "Volume",
            subtitle: nil, icon: "speaker.wave.2", level: 0.8,
            createdAt: t0.addingTimeInterval(0.3), expiresAt: t0.addingTimeInterval(1.8), requiresAcknowledgement: false
        )
        bus.upsert(vol2, now: t0.addingTimeInterval(0.3))
        XCTAssertEqual(bus.records.count, 2)
        XCTAssertEqual(bus.active?.level, 0.8)

        // Critical alert displaces volume, stays across expiry until explicitly acknowledged.
        bus.upsert(alert, now: t0.addingTimeInterval(0.4))
        XCTAssertEqual(bus.active?.id, "ai.alert.1")
        bus.pruneExpired(now: t0.addingTimeInterval(2.0))
        XCTAssertEqual(bus.active?.id, "ai.alert.1")
        XCTAssertTrue(bus.acknowledge(id: "ai.alert.1"))
        // Volume expired at t+1.8, clipboard still alive until t+3.5!
        XCTAssertEqual(bus.active?.id, "clipboard|hello")
    }

    func testResolvedNotchSurfaceGraphiteInkTokensAdaptToLightAndDarkPlates() {
        let dark = NotchSurfaceAppearance(preset: .oledBlack).effectiveAppearance(isLowPowerMode: false)
        XCTAssertFalse(dark.usesDarkInk)
        XCTAssertEqual(dark.primaryInkOpacity, SideDeckGraphite.ink, accuracy: 0.001)
        XCTAssertEqual(dark.secondaryInkOpacity, SideDeckGraphite.secondaryInk, accuracy: 0.001)
        XCTAssertEqual(dark.cardFill.a, SideDeckGraphite.card, accuracy: 0.001)

        let light = NotchSurfaceAppearance(preset: .snow).effectiveAppearance(isLowPowerMode: false)
        XCTAssertTrue(light.usesDarkInk)
        XCTAssertLessThan(light.primaryInk.r, 0.2)
    }

    func testThemedSurfaceChangesLyricInkParity() {
        let oled = NotchSurfaceAppearance(preset: .oledBlack).effectiveAppearance(isLowPowerMode: false)
        let snow = NotchSurfaceAppearance(preset: .snow).effectiveAppearance(isLowPowerMode: false)
        XCTAssertNotEqual(oled.primaryInkOpacity, snow.primaryInkOpacity, accuracy: 0.001)
        // Default lyric ink matches the dark plate's SideDeckGraphite value.
        XCTAssertEqual(oled.primaryInkOpacity, SideDeckGraphite.ink, accuracy: 0.001)
    }

    func testLyricSurfaceStyleClampsAndRoundTrips() {
        let s = LyricSurfaceStyle(theme: "snow", width: 100, opacity: 2.0, fontSize: 4, clickThrough: true)
        XCTAssertEqual(s.width, LyricSurfaceStyle.widthRange.lowerBound)
        XCTAssertEqual(s.opacity, LyricSurfaceStyle.opacityRange.upperBound)
        XCTAssertEqual(s.fontSize, LyricSurfaceStyle.fontSizeRange.lowerBound)
        let suite = UserDefaults(suiteName: "lyricstyle-test")!
        suite.removePersistentDomain(forName: "lyricstyle-test")
        s.save(to: suite)
        let loaded = LyricSurfaceStyle.load(from: suite)
        XCTAssertEqual(loaded, s)
    }
}
