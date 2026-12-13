import XCTest

// TH-3a — the one menu bar setting the page reads. Compiled into the test target directly.
//
// The section/group/profile/Zen model that shipped with TH-3a had no consumer and is deleted; its
// tests went with it. What is left is the value the lane probe and the metric gate actually read.

final class MenuBarThawPlanTests: XCTestCase {
    private func suite() -> (String, UserDefaults) {
        let name = "thaw.plan.tests.\(UUID().uuidString)"
        return (name, UserDefaults(suiteName: name)!)
    }

    func testSettingsRoundTripThroughStorage() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarThawStore(defaults: defaults)

        var s = MenuBarThawSettings()
        s.notchClearance = 32
        s.keepItemsClearOfNotch = false
        XCTAssertTrue(store.save(s))
        XCTAssertEqual(store.load(), s)

        // An empty store reads as defaults, not as a crash or a nil.
        defaults.removePersistentDomain(forName: name)
        XCTAssertEqual(store.load(), MenuBarThawSettings())
    }

    func testSecondSaveOfTheSameValueWritesNothing() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarThawStore(defaults: defaults)

        XCTAssertTrue(store.save(MenuBarThawSettings()))
        XCTAssertFalse(store.save(MenuBarThawSettings()), "same value, no second write")
        var changed = MenuBarThawSettings()
        changed.notchClearance = 40
        XCTAssertTrue(store.save(changed), "a real change still writes")
    }

    /// A blob written by the deleted model still loads. Its extra fields are ignored, and the
    /// clearance it carried survives: a user who set 32 pt keeps 32 pt.
    func testABlobFromTheEarlierModelStillLoads() throws {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let legacy = """
        {"schemaVersion":1,"items":[],"groups":[],"profiles":[],"revealTrigger":"hotkey",
         "rehide":"focusedApp","rehideInterval":42,"keepItemsClearOfNotch":false,
         "notchClearance":32,"zenWhilePresenting":true}
        """
        defaults.set(Data(legacy.utf8), forKey: MenuBarThawStore.defaultsKey)

        let loaded = MenuBarThawStore(defaults: defaults).load()
        XCTAssertEqual(loaded.notchClearance, 32)
        XCTAssertFalse(loaded.keepItemsClearOfNotch)
    }

    /// A fresh install ships with the Thaw notch behaviour on: the switch is on and the gap is
    /// Thaw's own 24 pt. Pinned here because a default that quietly flips is invisible until an item
    /// sits under the cutout.
    func testTheNotchKeepoutIsOnForAFreshInstall() {
        let fresh = MenuBarThawSettings()
        XCTAssertTrue(fresh.keepItemsClearOfNotch)
        XCTAssertEqual(fresh.resolvedClearance, 24)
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
}
