import XCTest

// TH-3a — the pure menu bar customisation model. Compiled into the test target directly.

final class MenuBarThawPlanTests: XCTestCase {
    private func settings() -> MenuBarThawSettings {
        var s = MenuBarThawSettings()
        s.groups = [MenuBarThawGroup(id: "g1", name: "System"), MenuBarThawGroup(id: "g2", name: "Media", showsAsFolder: true)]
        s.items = [
            MenuBarThawItem(id: "com.apple.controlcenter:Item-0", section: .hidden),
            MenuBarThawItem(id: "com.example.cpu:Battery", section: .visible, groupID: "g1"),
            MenuBarThawItem(id: "com.example.cpu:CPU", section: .alwaysHidden, groupID: "g1"),
            MenuBarThawItem(id: "com.example.music:Player", section: .visible, groupID: "g2")
        ]
        return s
    }

    // MARK: - Sections

    func testItemIdentityRoundTripsThroughStorage() {
        let suite = "thaw.plan.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MenuBarThawStore(defaults: defaults)

        var s = settings()
        s.revealTrigger = .hotkey
        s.rehide = .focusedApp
        s.notchClearance = 32
        XCTAssertTrue(store.save(s))
        XCTAssertEqual(store.load(), s)

        // An empty store reads as defaults, not as a crash or a nil.
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(store.load(), MenuBarThawSettings())
    }

    func testSecondSaveOfTheSameValueWritesNothing() {
        let suite = "thaw.plan.idempotent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MenuBarThawStore(defaults: defaults)

        XCTAssertTrue(store.save(settings()))
        XCTAssertFalse(store.save(settings()), "same value, no second write")
        XCTAssertTrue(store.save(MenuBarThawSettings()), "a real change still writes")
    }

    func testItemsKeepTheirSectionAndGroupMembershipAcrossSections() {
        let s = settings()
        XCTAssertEqual(s.item("com.example.cpu:CPU")?.section, .alwaysHidden)
        XCTAssertEqual(s.item("com.example.cpu:CPU")?.groupID, "g1")
        XCTAssertEqual(s.item("com.example.cpu:Battery")?.groupID, "g1")
        XCTAssertNil(s.item("com.apple.controlcenter:Item-0")?.groupID)
    }

    func testSectionListingKeepsGroupMembersTogether() {
        let s = settings()
        XCTAssertEqual(s.itemIDs(in: .visible), [
            "com.example.cpu:Battery",
            "com.example.music:Player"
        ])
        XCTAssertEqual(s.itemIDs(in: .alwaysHidden), ["com.example.cpu:CPU"])
    }

    // MARK: - Profiles

    func testDisplayBindingBeatsSpaceWhichBeatsFocus() {
        var s = settings()
        s.profiles = [
            MenuBarThawProfile(id: "focus", name: "Work", focusName: "Work", sections: ["com.example.cpu:CPU": .hidden]),
            MenuBarThawProfile(id: "space", name: "Desk 2", spaceIndex: 1, sections: ["com.example.cpu:CPU": .alwaysHidden]),
            MenuBarThawProfile(id: "display", name: "LG", displayUUID: "LG-1", sections: ["com.example.cpu:CPU": .visible])
        ]

        XCTAssertEqual(
            s.section(forItemID: "com.example.cpu:CPU", displayUUID: "LG-1", spaceIndex: 1, focusName: "Work"),
            .visible,
            "the display binding wins over Space and Focus"
        )
        XCTAssertEqual(
            s.section(forItemID: "com.example.cpu:CPU", displayUUID: "BUILT-IN", spaceIndex: 1, focusName: "Work"),
            .alwaysHidden,
            "Space wins over Focus"
        )
        XCTAssertEqual(
            s.section(forItemID: "com.example.cpu:CPU", displayUUID: "BUILT-IN", spaceIndex: 3, focusName: "Work"),
            .hidden
        )
        XCTAssertEqual(
            s.section(forItemID: "com.example.cpu:CPU", displayUUID: "BUILT-IN", spaceIndex: 3, focusName: "Home"),
            .alwaysHidden,
            "no profile matches, so the item keeps its own section"
        )
    }

    func testProfileTieBreaksStably() {
        var s = settings()
        s.profiles = [
            MenuBarThawProfile(id: "b", name: "B", spaceIndex: 2, sections: ["com.example.cpu:CPU": .hidden]),
            MenuBarThawProfile(id: "a", name: "A", spaceIndex: 2, sections: ["com.example.cpu:CPU": .visible])
        ]
        XCTAssertEqual(s.matchingProfile(displayUUID: nil, spaceIndex: 2, focusName: nil)?.id, "a")
    }

    func testActiveProfileAppliesOnlyInsideItsContext() {
        var s = settings()
        s.profiles = [MenuBarThawProfile(id: "work", name: "Work", focusName: "Work", sections: ["com.example.cpu:CPU": .hidden])]
        s.activeProfileID = "work"
        XCTAssertEqual(s.section(forItemID: "com.example.cpu:CPU", focusName: "Work"), .hidden)
        XCTAssertEqual(s.section(forItemID: "com.example.cpu:CPU", focusName: "Home"), .alwaysHidden,
                       "the active profile does not leak into another context")
    }

    // MARK: - Zen

    func testAutomaticZenEngagesOnceAndWithdrawsWhenEverySourceClears() {
        var zen = MenuBarThawZenPlan()
        XCTAssertFalse(zen.isZen)
        XCTAssertTrue(zen.set(true, reason: .screenSharing))
        XCTAssertFalse(zen.set(true, reason: .screenSharing), "a repeated signal is not a new request")
        XCTAssertFalse(zen.set(true, reason: .recording), "Zen is already engaged, so nothing changes")
        XCTAssertTrue(zen.isZen)

        XCTAssertFalse(zen.set(false, reason: .screenSharing), "recording still wants Zen")
        XCTAssertTrue(zen.set(false, reason: .recording))
        XCTAssertFalse(zen.isZen)
    }

    func testManualZenOutlivesAutomaticSources() {
        var zen = MenuBarThawZenPlan()
        zen.takeManualOwnership(isZen: true)
        XCTAssertFalse(zen.set(true, reason: .recording), "a manual toggle declines the asking source")
        XCTAssertTrue(zen.isZen)

        zen.takeManualOwnership(isZen: false)
        XCTAssertTrue(zen.isZen, "the source is still asking, so Zen stays while it does")
        XCTAssertFalse(zen.set(false, reason: .recording), "nothing was engaged automatically, so nothing withdraws")
        XCTAssertFalse(zen.isZen)
        XCTAssertTrue(zen.set(true, reason: .recording), "once the manual hold ends the source can engage again")
    }

    // MARK: - Rehide

    // MARK: - Notch clearance

    /// A fresh install ships with the Thaw notch behaviour on: the switch is on and the gap is
    /// Thaw's own 24 pt. Pinned here because a default that quietly flips is invisible until an item
    /// sits under the cutout.
    func testTheNotchKeepoutIsOnForAFreshInstall() {
        let fresh = MenuBarThawSettings()
        XCTAssertTrue(fresh.keepItemsClearOfNotch)
        XCTAssertEqual(fresh.resolvedClearance, 24)
        XCTAssertTrue(fresh.keepItemsClearOfNotch, "the page switch and the lane probe read this one flag")
    }


    /// Thaw decides which items fit with a fixed 24 pt gap. A slider that went below it would place
    /// KatiKati's items where Thaw expects none, so the stored value cannot go below it either.
    func testClearanceStopsAtThawsNotchGap() {
        var s = MenuBarThawSettings()
        XCTAssertEqual(s.resolvedClearance, 24)
        XCTAssertFalse(s.setNotchClearance(8), "clamps back to the same value, so no write")
        XCTAssertEqual(s.notchClearance, 24, "8 pt is inside the gap Thaw keeps")
        XCTAssertTrue(s.setNotchClearance(30))
        XCTAssertTrue(s.setNotchClearance(999))
        XCTAssertEqual(s.resolvedClearance, 48)
        XCTAssertEqual(MenuBarThawSettings.clampedClearance(.nan), 24, "a non-finite value falls back")
        XCTAssertEqual(MenuBarThawSettings.clearanceRange, 24...48)
    }

    func testRehideIntervalClampsAndOnlyWritesOnChange() {
        var s = MenuBarThawSettings()
        XCTAssertEqual(s.resolvedRehideInterval, 10)
        XCTAssertTrue(s.setRehideInterval(0.2))
        XCTAssertEqual(s.rehideInterval, 1, "clamped to the low end")
        XCTAssertFalse(s.setRehideInterval(0.5), "clamps back to the same value, so no write")
        XCTAssertTrue(s.setRehideInterval(999))
        XCTAssertEqual(s.resolvedRehideInterval, 60)
        XCTAssertEqual(MenuBarThawSettings.clampedInterval(.nan), 10, "a non-finite value falls back")
    }
}
