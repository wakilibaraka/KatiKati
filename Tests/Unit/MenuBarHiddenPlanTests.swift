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
}
