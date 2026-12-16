import XCTest

// TH-6 — native hidden menu bar items: identity, protected items, stored set and the hide/reveal plan.

final class MenuBarHiddenPlanTests: XCTestCase {
    private func suite() -> (String, UserDefaults) {
        let name = "MenuBarHiddenPlanTests.\(UUID().uuidString)"
        return (name, UserDefaults(suiteName: name)!)
    }

    private let leaf = MenuBarHiddenItem(bundleIdentifier: "com.satwik.Leaf", name: "Leaf")
    private let notion = MenuBarHiddenItem(bundleIdentifier: "notion.id", name: "Notion")
    private let controlCenter = MenuBarHiddenItem(bundleIdentifier: "com.apple.controlcenter", name: "Control Center")
    private let own = MenuBarHiddenItem(bundleIdentifier: "com.katikati.app", name: "KatiKati")

    func testAppleAndOwnItemsAreProtected() {
        XCTAssertTrue(MenuBarHiddenRules.isProtected(controlCenter))
        XCTAssertTrue(MenuBarHiddenRules.isProtected(own))
        XCTAssertTrue(MenuBarHiddenRules.isProtected(MenuBarHiddenItem(bundleIdentifier: "", name: "x")))
        XCTAssertFalse(MenuBarHiddenRules.isProtected(leaf))
        XCTAssertEqual(MenuBarHiddenRules.effectiveHidden([controlCenter, leaf, own, leaf]), [leaf])
    }

    func testStoreRoundTripAndNoSecondWrite() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarHiddenStore(defaults: defaults)

        var s = MenuBarHiddenSettings()
        s.hiddenItems = [leaf, notion]
        XCTAssertTrue(store.save(s))
        XCTAssertEqual(store.load(), s)
        XCTAssertFalse(store.save(s), "same value, no second write")

        XCTAssertTrue(store.setHidden(leaf, false))
        XCTAssertEqual(store.load().hiddenItems, [notion])
        XCTAssertFalse(store.setHidden(leaf, false), "already gone, no write")
        XCTAssertFalse(store.setHidden(controlCenter, true), "an Apple item is never stored")
    }

    func testAnEmptyStoreReadsAsDefaults() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(MenuBarHiddenStore(defaults: defaults).load(), MenuBarHiddenSettings())
    }

    func testPlanHidesWantedLiveItemsAndRevealsWhenAsked() {
        let hidden = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf, notion, controlCenter],
            live: [leaf, notion],
            currentlyHidden: [],
            isRevealed: false)
        XCTAssertEqual(hidden.toHide, [leaf, notion])
        XCTAssertTrue(hidden.toReveal.isEmpty)
        XCTAssertEqual(hidden.hiddenCount, 2)

        let revealed = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf, notion],
            live: [leaf, notion],
            currentlyHidden: [leaf, notion],
            isRevealed: true)
        XCTAssertTrue(revealed.toHide.isEmpty)
        XCTAssertEqual(revealed.toReveal, [leaf, notion])
        XCTAssertEqual(revealed.hiddenCount, 0)
    }

    func testAlreadyHiddenItemsAreNotMovedAgain() {
        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf, notion],
            live: [leaf, notion],
            currentlyHidden: [leaf],
            isRevealed: false)
        XCTAssertEqual(plan.toHide, [notion])
        XCTAssertTrue(plan.toReveal.isEmpty)
        XCTAssertEqual(plan.hiddenCount, 2)
    }

    func testAnItemRemovedFromTheHiddenSetIsRevealed() {
        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: [notion],
            live: [leaf, notion],
            currentlyHidden: [leaf, notion],
            isRevealed: false)
        XCTAssertEqual(plan.toReveal, [leaf])
        XCTAssertTrue(plan.toHide.isEmpty)
    }

    func testAnAppThatQuitHasNothingLeftToHide() {
        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf, notion],
            live: [leaf],
            currentlyHidden: [],
            isRevealed: false)
        XCTAssertEqual(plan.toHide, [leaf])
        XCTAssertEqual(plan.hiddenCount, 1)
    }

    // MARK: - Restart, restore and fail-closed

    /// The saved origin and the hidden set survive a restart, and the new session can put the item
    /// back without ever recording an off-bar reading as its home.
    func testSavedOriginSurvivesRestartAndDrivesReveal() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let first = MenuBarHiddenStore(defaults: defaults)
        var s = MenuBarHiddenSettings()
        s.hiddenItems = [leaf]
        s.savedOrigins = [MenuBarHiddenOrigin(item: leaf, x: 1755, y: -1437)]
        XCTAssertTrue(first.save(s))

        // A second session reads the same defaults.
        let restarted = MenuBarHiddenStore(defaults: defaults)
        let loaded = restarted.load()
        XCTAssertEqual(loaded.hiddenItems, [leaf])
        XCTAssertEqual(restarted.origin(for: leaf), CGPoint(x: 1755, y: -1437))

        // Still hidden: the item is already off the bar, so there is nothing new to move.
        let stillHidden = MenuBarHiddenPlanner.plan(
            hiddenItems: loaded.hiddenItems,
            live: [leaf, notion],
            currentlyHidden: [leaf],
            isRevealed: false,
            isAccessibilityTrusted: true)
        XCTAssertTrue(stillHidden.toHide.isEmpty)
        XCTAssertEqual(stillHidden.hiddenCount, 1)

        // Reveal after restart, then the saved origin is cleared.
        let reveal = MenuBarHiddenPlanner.plan(
            hiddenItems: loaded.hiddenItems,
            live: [leaf, notion],
            currentlyHidden: [leaf],
            isRevealed: true,
            isAccessibilityTrusted: true)
        XCTAssertEqual(reveal.toReveal, [leaf])
        XCTAssertTrue(restarted.clearOrigin(for: leaf))
        XCTAssertNil(restarted.origin(for: leaf))
    }

    /// A restart where the system put the item back on the bar hides it again and keeps the old home.
    func testRestartRehidesAVisibleItemAndKeepsItsOrigin() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarHiddenStore(defaults: defaults)
        var s = MenuBarHiddenSettings()
        s.hiddenItems = [leaf]
        s.savedOrigins = [MenuBarHiddenOrigin(item: leaf, x: 1755, y: -1437)]
        XCTAssertTrue(store.save(s))

        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: store.load().hiddenItems,
            live: [leaf],
            currentlyHidden: [],
            isRevealed: false,
            isAccessibilityTrusted: true)
        XCTAssertEqual(plan.toHide, [leaf])
        XCTAssertFalse(store.setOrigin(MenuBarHiddenOrigin(item: leaf, x: -1245, y: -1437)),
                       "an off-bar reading never replaces the saved home")
        XCTAssertEqual(store.origin(for: leaf), CGPoint(x: 1755, y: -1437))
    }

    func testNoAccessibilityPlansNoHideAndNoReveal() {
        let hide = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf, notion],
            live: [leaf, notion],
            currentlyHidden: [],
            isRevealed: false,
            isAccessibilityTrusted: false)
        XCTAssertTrue(hide.toHide.isEmpty, "nothing is moved without Accessibility")
        XCTAssertTrue(hide.toReveal.isEmpty)
        XCTAssertEqual(hide.hiddenCount, 0)

        let reveal = MenuBarHiddenPlanner.plan(
            hiddenItems: [leaf],
            live: [leaf],
            currentlyHidden: [leaf],
            isRevealed: true,
            isAccessibilityTrusted: false)
        XCTAssertTrue(reveal.toHide.isEmpty)
        XCTAssertTrue(reveal.toReveal.isEmpty, "nothing is put back without Accessibility either")
        XCTAssertEqual(reveal.hiddenCount, 1)
    }

    func testProtectedOriginsAreNeverStored() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarHiddenStore(defaults: defaults)
        XCTAssertFalse(store.setOrigin(MenuBarHiddenOrigin(item: controlCenter, x: 1, y: 2)))
        XCTAssertFalse(store.setOrigin(MenuBarHiddenOrigin(item: own, x: 1, y: 2)))
        XCTAssertNil(store.origin(for: controlCenter))
        XCTAssertNil(store.origin(for: own))
    }

    func testABlobWithoutOriginsStillLoads() throws {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let legacy = """
        {"schemaVersion":1,"hiddenItems":[{"bundleIdentifier":"com.satwik.Leaf","name":"Leaf"}]}
        """
        defaults.set(Data(legacy.utf8), forKey: MenuBarHiddenStore.defaultsKey)
        let loaded = MenuBarHiddenStore(defaults: defaults).load()
        XCTAssertEqual(loaded.hiddenItems, [leaf])
        XCTAssertTrue(loaded.savedOrigins.isEmpty)
    }

    func testSavingAnOriginIsARealChange() {
        let (name, defaults) = suite()
        defer { defaults.removePersistentDomain(forName: name) }
        let store = MenuBarHiddenStore(defaults: defaults)
        var s = MenuBarHiddenSettings()
        s.hiddenItems = [leaf]
        XCTAssertTrue(store.save(s))
        XCTAssertTrue(store.setOrigin(MenuBarHiddenOrigin(item: leaf, x: 1755, y: -1437)))
        XCTAssertFalse(store.setOrigin(MenuBarHiddenOrigin(item: leaf, x: 1755, y: -1437)))
    }
}
