import CoreGraphics
import XCTest
@testable import KatiKati

final class NotchRestArbitratorTests: XCTestCase {
    private let storage = NotchWingClaim(slot: .storage, symbol: "internaldrive", text: "142 GB", compactText: "142G", updatedAt: 1)
    private let battery = NotchWingClaim(slot: .battery, symbol: "battery.75", text: "84%", compactText: "84", updatedAt: 1)

    private func notchedGeometry(earWidth: CGFloat = 64, cutout: CGFloat = 183) -> NotchWingGeometry {
        .notched(earWidth: earWidth, cameraKeepoutWidth: cutout)
    }

    private let lgNotchless = NotchWingGeometry.notchless(capsuleWidth: 420)

    func testDefaultRestIsStorageLeftBatteryRight() {
        let plan = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: notchedGeometry())
        XCTAssertEqual(plan.left.slot, .storage)
        XCTAssertEqual(plan.right.slot, .battery)
        XCTAssertTrue(plan.left.isDefaultAnchor)
        XCTAssertTrue(plan.right.isDefaultAnchor)
        XCTAssertEqual(plan.left.presentation, .full(symbol: "internaldrive", text: "142 GB"))
        XCTAssertEqual(plan.right.presentation, .full(symbol: "battery.75", text: "84%"))
        XCTAssertEqual(plan.overflowCount, 0)
        XCTAssertTrue(plan.satisfiesOneWingCap)
    }

    func testStoredWingPreferencesRoundTripAndSanitise() {
        let name = "NotchRestPreferencesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let initial = NotchWingPreferences.current(defaults)
        XCTAssertEqual(initial.leftAnchor, .storage)
        XCTAssertEqual(initial.rightAnchor, .battery)
        XCTAssertTrue(initial.allowsCoexistence)
        XCTAssertEqual(initial.hoverBehavior, .dwellToWing)

        defaults.set("battery", forKey: NotchWingPreferences.leftAnchorKey)
        defaults.set("storage", forKey: NotchWingPreferences.rightAnchorKey)
        defaults.set(false, forKey: NotchWingPreferences.coexistenceKey)
        defaults.set("openHome", forKey: NotchWingHoverBehavior.defaultsKey)
        let stored = NotchWingPreferences.current(defaults)
        XCTAssertEqual(stored.leftAnchor, .battery)
        XCTAssertEqual(stored.rightAnchor, .storage)
        XCTAssertFalse(stored.allowsCoexistence)
        XCTAssertEqual(stored.hoverBehavior, .openHome)

        defaults.set("music", forKey: NotchWingPreferences.leftAnchorKey)
        defaults.set("music", forKey: NotchWingPreferences.rightAnchorKey)
        let sanitised = NotchWingPreferences.current(defaults)
        XCTAssertEqual(sanitised.leftAnchor, .storage)
        XCTAssertEqual(sanitised.rightAnchor, .battery)
    }

    func testSwappedAnchorsAndInvalidAnchorSanitising() {
        let swapped = NotchWingPreferences(leftAnchor: .battery, rightAnchor: .storage)
        let plan = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: notchedGeometry(), preferences: swapped)
        XCTAssertEqual(plan.left.slot, .battery)
        XCTAssertEqual(plan.right.slot, .storage)
        let invalid = NotchWingPreferences(leftAnchor: .storage, rightAnchor: .storage)
        XCTAssertEqual(invalid.leftAnchor, .storage)
        XCTAssertEqual(invalid.rightAnchor, .battery)
        XCTAssertEqual(NotchWingPreferences(leftAnchor: .music).leftAnchor, .storage)
    }

    func testOneWingCapNeverLetsOneActivityOwnBothWings() {
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom 14:22", compactText: "Zoom", updatedAt: 2)
        let older = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom 00:01", compactText: "Zoom", updatedAt: 1)
        let plan = NotchRestArbitrator.resolve(claims: [zoom, older, battery], geometry: notchedGeometry())
        XCTAssertEqual(plan.left.slot, .call)
        XCTAssertEqual(plan.right.slot, .battery)
        XCTAssertEqual(plan.left.presentation?.text, "Zoom")
        XCTAssertNotEqual(plan.left.slot, plan.right.slot)
        XCTAssertTrue(plan.satisfiesOneWingCap)
    }

    func testCallAndAICoexistLeftAndRight() {
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom 14:22", compactText: "Zoom", updatedAt: 2)
        let ai = NotchWingClaim(slot: .ai, symbol: "sparkles", text: "AI 84%", compactText: "AI", updatedAt: 3)
        let plan = NotchRestArbitrator.resolve(claims: [ai, zoom, storage, battery], geometry: notchedGeometry())
        XCTAssertEqual(plan.left.slot, .call, "call outranks AI")
        XCTAssertEqual(plan.right.slot, .ai)
        XCTAssertFalse(plan.left.isDefaultAnchor)
        XCTAssertFalse(plan.right.isDefaultAnchor)
        XCTAssertTrue(plan.satisfiesOneWingCap)
    }

    func testAIAlonePairsWithRightBatteryAnchorAndMusicWithBattery() {
        let ai = NotchWingClaim(slot: .ai, symbol: "sparkles", text: "AI 84%", compactText: "AI", updatedAt: 2)
        let plan = NotchRestArbitrator.resolve(claims: [ai, storage, battery], geometry: lgNotchless)
        XCTAssertEqual(plan.left.slot, .ai)
        XCTAssertEqual(plan.right.slot, .battery)
        let music = NotchWingClaim(slot: .music, symbol: "music.note", text: "Song", compactText: "Song", updatedAt: 2)
        let musicPlan = NotchRestArbitrator.resolve(claims: [music, storage, battery], geometry: lgNotchless)
        XCTAssertEqual(musicPlan.left.slot, .music)
        XCTAssertEqual(musicPlan.right.slot, .battery)
    }

    func testThirdActivityBecomesOverflowBadgeOnRightWing() {
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom 14:22", compactText: "Zoom", updatedAt: 2)
        let ai = NotchWingClaim(slot: .ai, symbol: "sparkles", text: "AI 84%", compactText: "AI", updatedAt: 3)
        let music = NotchWingClaim(slot: .music, symbol: "music.note", text: "Song Title", compactText: "Song", updatedAt: 1)
        let plan = NotchRestArbitrator.resolve(claims: [zoom, ai, music, storage, battery], geometry: lgNotchless)
        XCTAssertEqual(plan.left.slot, .call)
        XCTAssertEqual(plan.right.slot, .ai)
        XCTAssertEqual(plan.overflowCount, 1)
        XCTAssertEqual(plan.right.shownOverflowBadge, 1)
        XCTAssertEqual(plan.left.shownOverflowBadge, 0)
        XCTAssertLessThanOrEqual(plan.right.usedWidth, lgNotchless.wingBudget)
        XCTAssertLessThanOrEqual(plan.left.usedWidth, lgNotchless.wingBudget)
    }

    func testCoexistenceOffKeepsOneActivityAndOverflowsTheRest() {
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom", updatedAt: 2)
        let ai = NotchWingClaim(slot: .ai, symbol: "sparkles", text: "AI", updatedAt: 3)
        let prefs = NotchWingPreferences(allowsCoexistence: false)
        let plan = NotchRestArbitrator.resolve(claims: [zoom, ai, storage, battery], geometry: lgNotchless, preferences: prefs)
        XCTAssertEqual(plan.left.slot, .call)
        XCTAssertEqual(plan.right.slot, .battery)
        XCTAssertEqual(plan.overflowCount, 1)
    }

    func testNarrowNotchedBudgetDowngradesPresentationInsteadOfClipping() {
        // A real 14" notched capsule gives each wing about 56 pt.
        let geometry = notchedGeometry(earWidth: 64, cutout: 183)
        XCTAssertEqual(geometry.wingBudget, 56, accuracy: 0.01)
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom · 14:22", compactText: "Zoom", updatedAt: 2)
        let plan = NotchRestArbitrator.resolve(claims: [zoom, storage, battery], geometry: geometry)
        XCTAssertEqual(plan.left.presentation, .compact(symbol: "video.fill", text: "Zoom"))
        XCTAssertLessThanOrEqual(plan.left.usedWidth, geometry.wingBudget)
        XCTAssertLessThanOrEqual(plan.right.usedWidth, geometry.wingBudget)

        // Narrow wing (16 pt): only the icon fits.
        let tiny = notchedGeometry(earWidth: 24, cutout: 183)
        XCTAssertEqual(tiny.wingBudget, 16, accuracy: 0.01)
        let glyphOnly = NotchRestArbitrator.resolve(claims: [zoom, storage, battery], geometry: tiny)
        XCTAssertEqual(glyphOnly.left.slot, .call)
        XCTAssertEqual(glyphOnly.left.presentation, .glyph(symbol: "video.fill"))

        // Zero geometry: nothing clips; anchors are reported but draw nothing.
        let none = notchedGeometry(earWidth: 0, cutout: 183)
        XCTAssertEqual(none.wingBudget, 8, accuracy: 0.01)
        let empty = NotchRestArbitrator.resolve(claims: [zoom, storage, battery], geometry: none)
        XCTAssertNil(empty.left.presentation)
        XCTAssertEqual(empty.left.usedWidth, 0)
    }

    func testNotchlessExternalDisplaySplitsCapsuleSideBySide() {
        // LG-style external display: floating capsule, no camera cut-out.
        let geometry = NotchWingGeometry.notchless(capsuleWidth: 420)
        XCTAssertEqual(geometry.wingBudget, 202, accuracy: 0.01)
        XCTAssertFalse(geometry.hasHardwareNotch)
        let zoom = NotchWingClaim(slot: .call, symbol: "video.fill", text: "Zoom · 14:22", compactText: "Zoom", updatedAt: 2)
        let ai = NotchWingClaim(slot: .ai, symbol: "sparkles", text: "AI Agent · 84%", compactText: "AI 84%", updatedAt: 3)
        let plan = NotchRestArbitrator.resolve(claims: [zoom, ai, storage, battery], geometry: geometry)
        XCTAssertEqual(plan.left.presentation, .full(symbol: "video.fill", text: "Zoom · 14:22"), "wide LG wing fits the full label")
        XCTAssertEqual(plan.right.presentation, .full(symbol: "sparkles", text: "AI Agent · 84%"))
        XCTAssertLessThanOrEqual(plan.left.usedWidth + plan.right.usedWidth, 420)
        XCTAssertNotEqual(plan.wingBudget, NotchWingGeometry.notched(earWidth: 64, cameraKeepoutWidth: 183).wingBudget)
    }

    func testHitZonesSplitWingsAroundTheCutoutAndKeepCenterForHome() {
        // Notched: cut-out centered, left and right wings either side.
        let capsule = CGRect(x: 100, y: 900, width: 311, height: 32)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 120, y: 916), in: capsule, hasHardwareNotch: true, cameraKeepoutWidth: 183), .left)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 390, y: 916), in: capsule, hasHardwareNotch: true, cameraKeepoutWidth: 183), .right)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 255, y: 916), in: capsule, hasHardwareNotch: true, cameraKeepoutWidth: 183), .center)
        XCTAssertNil(NotchRestHitZones.zone(for: CGPoint(x: 50, y: 916), in: capsule, hasHardwareNotch: true, cameraKeepoutWidth: 183))

        // Notchless external display: small center target so Home still has a zone.
        let flat = CGRect(x: 0, y: 1000, width: 420, height: 28)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 60, y: 1014), in: flat, hasHardwareNotch: false, cameraKeepoutWidth: 0), .left)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 360, y: 1014), in: flat, hasHardwareNotch: false, cameraKeepoutWidth: 0), .right)
        XCTAssertEqual(NotchRestHitZones.zone(for: CGPoint(x: 210, y: 1014), in: flat, hasHardwareNotch: false, cameraKeepoutWidth: 0), .center)
        XCTAssertEqual(NotchRestHitZones.centerWidth(capsuleWidth: 420, hasHardwareNotch: false, cameraKeepoutWidth: 0), 64, accuracy: 0.01)
    }

    func testCapsuleGeometryUsesNotchedOrNotchlessRules() {
        let notched = NotchMetrics(closedSize: CGSize(width: 185, height: 32), hasHardwareNotch: true,
                                   cameraKeepoutBox: CGRect(x: 0, y: 0, width: 183, height: 32))
        let g = NotchWingGeometry.capsule(width: 311, metrics: notched)
        XCTAssertTrue(g.hasHardwareNotch)
        XCTAssertEqual(g.wingBudget, 55, accuracy: 0.01)
        let flat = NotchMetrics(closedSize: CGSize(width: 185, height: 24), hasHardwareNotch: false)
        let fg = NotchWingGeometry.capsule(width: 420, metrics: flat)
        XCTAssertFalse(fg.hasHardwareNotch)
        XCTAssertEqual(fg.wingBudget, 194, accuracy: 0.01)
    }

    func testDegenerateGeometryNeverCrashesOrOverflows() {
        let geometry = NotchWingGeometry(totalWidth: -50, centerGapWidth: .nan, hasHardwareNotch: false)
        let plan = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: geometry)
        XCTAssertEqual(plan.wingBudget, 8, accuracy: 0.01)
        XCTAssertNil(plan.left.presentation)
        XCTAssertEqual(plan.left.usedWidth, 0)
        let huge = NotchWingGeometry.notchless(capsuleWidth: 100_000)
        let wide = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: huge)
        XCTAssertEqual(wide.left.presentation, .full(symbol: "internaldrive", text: "142 GB"))
    }

    func testEverySlotRoutesToItsDestinationAndCenterRoutesHome() {
        let expected: [NotchRestSlot: NotchRestDestination] = [
            .storage: .sideDeck(.storage),
            .battery: .notchPage(.peripherals),
            .music: .notchPage(.audioDeck),
            .call: .notchPage(.teleprompter),
            .ai: .notchPage(.aiTracker),
            .smartHome: .notchPage(.smartHome),
            .downloads: .sideDeck(.downloads),
            .timer: .notchPage(.studioHub),
        ]
        for slot in NotchRestSlot.allCases {
            XCTAssertEqual(slot.target, expected[slot], "\(slot)")
        }
        XCTAssertEqual(NotchRestSlot.storage.targetPage, nil)
        XCTAssertEqual(NotchRestSlot.battery.targetPage, .peripherals)
        XCTAssertEqual(NotchRestSlot.music.targetPage, .audioDeck)

        let plan = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: notchedGeometry())
        XCTAssertEqual(plan.destination(for: .left), .sideDeck(.storage))
        XCTAssertEqual(plan.destination(for: .right), .notchPage(.peripherals))
        XCTAssertEqual(plan.destination(for: .center), .notchPage(.home))
    }

    func testHoverOptionAOpensHomeOnAnyHover() {
        var resolver = NotchWingHoverResolver(behavior: .openHome)
        XCTAssertNil(resolver.hoverZone(focus: .none, now: 0))
        XCTAssertEqual(resolver.hoverZone(focus: .wing(.left), now: 0.01), .center)
        XCTAssertEqual(resolver.hoverZone(focus: .center, now: 0.02), .center)
        XCTAssertNil(resolver.highlightedWing)
        XCTAssertEqual(resolver.clickZone(focus: .wing(.left)), .left)
    }

    func testHoverOptionBDwellsThenDeepLinksAndSweepCancels() {
        var resolver = NotchWingHoverResolver(behavior: .dwellToWing)
        XCTAssertEqual(resolver.dwell, 0.3, accuracy: 0.001)
        // Sweep across the left wing on the way to the center: no wing opens, Home does.
        XCTAssertNil(resolver.hoverZone(focus: .wing(.left), now: 1.00))
        XCTAssertEqual(resolver.highlightedWing, .left, "the wing glows during the dwell")
        XCTAssertEqual(resolver.hoverZone(focus: .center, now: 1.10), .center)
        XCTAssertNil(resolver.highlightedWing)

        // Rest on the right wing: wait 300 ms, then it opens once.
        XCTAssertNil(resolver.hoverZone(focus: .wing(.right), now: 2.00))
        XCTAssertNil(resolver.hoverZone(focus: .wing(.right), now: 2.20))
        XCTAssertEqual(resolver.hoverZone(focus: .wing(.right), now: 2.30), .right)
        XCTAssertNil(resolver.hoverZone(focus: .wing(.right), now: 2.50), "fires once, not every tick")
        XCTAssertNil(resolver.hoverZone(focus: .none, now: 2.60))
        XCTAssertEqual(resolver.hoverZone(focus: .wing(.right), now: 3.00), nil)
        XCTAssertEqual(resolver.hoverZone(focus: .wing(.right), now: 3.30), .right, "re-arms after leaving")

        // Click is instant and ignores the dwell.
        XCTAssertEqual(resolver.clickZone(focus: .wing(.left)), .left)
        XCTAssertEqual(resolver.clickZone(focus: .center), .center)
        XCTAssertNil(resolver.clickZone(focus: .none))

        // A dwell on a wing maps to that wing's slot destination.
        let plan = NotchRestArbitrator.resolve(claims: [storage, battery], geometry: notchedGeometry())
        XCTAssertEqual(plan.destination(for: .left), .sideDeck(.storage))
        XCTAssertEqual(plan.destination(for: .right), .notchPage(.peripherals))
    }
}
