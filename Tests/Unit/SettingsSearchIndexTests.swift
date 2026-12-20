import XCTest
@testable import KatiKati

final class SettingsSearchIndexTests: XCTestCase {
    func testFuzzyTyposAndSynonymsResolveExpectedTabs() {
        XCTAssertEqual(SettingsSearchIndex.matchingTabs(for: "wether").first, .weather)
        XCTAssertEqual(SettingsSearchIndex.matchingTabs(for: "launchr").first, .launcher)
        XCTAssertEqual(SettingsSearchIndex.matchingTabs(for: "autohide").first, .dockItems)
        XCTAssertEqual(SettingsSearchIndex.matchingTabs(for: "spaces").first, .displaysSpaces)
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "raycast").contains(.commandBar))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "wings").contains(.dockItems))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "glass").contains(.appearance))
    }

    func testSideDeckPaneIsReachableByEveryControlAndSynonym() {
        let rows = SettingsSearchIndex.rowContentByTab[.sideDeck] ?? []
        for control in ["Style", "Size Preset", "Size", "Identity Strip", "Edge Controls",
                        "Default Page", "Vertical Dock Collision", "Display"] {
            XCTAssertTrue(rows.contains(control), "the Side Deck pane's \(control) row is indexed")
            XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: control).contains(.sideDeck),
                          "\(control) reaches the Side Deck pane")
        }
        for synonym in ["graphite", "vivid", "size preset", "default page", "smart home",
                         "lights", "floor plan"] {
            XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: synonym).contains(.sideDeck),
                          "\(synonym) reaches the Side Deck pane")
        }
        XCTAssertEqual(SettingsSearchIndex.matchingTabs(for: "graphite").first, .sideDeck,
                       "graphite names the Side Deck's own style, not another page")
    }

    func testRowContentSearchIndexesMovedAndNestedSettings() {
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Detached Capsule").contains(.dockItems))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Left Wing").contains(.dockItems))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Mission Control").contains(.experimental))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "F2 Rename").contains(.keyboard))
    }

    func testAliasesAndTyposOpenTheExpectedPage() {
        let cases: [(String, SettingsTab)] = [
            ("taskbar", .dockItems), ("alt-tab", .windowManagement), ("tilling", .tiling),
            ("notsh", .notch), ("swicher", .windowManagement), ("wingz", .dockItems),
            ("Spotlight", .commandBar)
        ]
        for (query, tab) in cases {
            XCTAssertEqual(SettingsSearchIndex.results(for: query).first?.tab, tab, query)
        }
    }

    func testSearchResultCarriesControlAndSubsection() {
        let match = SettingsSearchIndex.results(for: "Keep the window box on the desktop").first
        XCTAssertEqual(match?.tab, .dockWindows)
        XCTAssertEqual(match?.section, "desktop")
        XCTAssertEqual(match?.row, "Keep the window box on the desktop")
        XCTAssertEqual(SettingsSearchIndex.results(for: "Wing Spacing").first?.section, "wings")
    }

    func testResolvedRowQueryMapsSynonymsToConcreteRowTitles() {
        let resolved = SettingsSearchIndex.resolvedRowQuery(for: .dockItems, userQuery: "autohide")
        XCTAssertEqual(resolved.lowercased(), "hide dock")
    }

    func testSmartHomeAndNotchControlsAreIndexed() {
        XCTAssertEqual(SettingsSearchIndex.results(for: "Pill Tap Action").first?.tab, .smartHome)
        XCTAssertEqual(SettingsSearchIndex.results(for: "Closed-Notch Pill").first?.tab, .smartHome)
        XCTAssertTrue(SettingsSearchIndex.results(for: "Skip Step").contains { $0.tab == .notch })
    }

    func testRestingWingControlsAreIndexedOnTheNotchPage() {
        for row in ["Notch Wings", "Left Wing Anchor", "Right Wing Anchor", "Allow Two Activities",
                    "Wing Hover", "Open Home on Hover", "Dwell 300 ms to Wing"] {
            XCTAssertTrue(SettingsSearchIndex.results(for: row).contains { $0.tab == .notch }, row)
        }
    }

    func testContextProfilesAndShelfAutomationAreIndexed() {
        for row in ["Context Profiles", "Add Profile", "Requires Focus", "App Bundle IDs"] {
            XCTAssertTrue(SettingsSearchIndex.results(for: row).contains { $0.tab == .notch }, row)
        }
        for row in ["Automation Rules", "Add Rule", "Name Contains", "Run OCR", "Convert to PNG"] {
            XCTAssertTrue(SettingsSearchIndex.results(for: row).contains { $0.tab == .shelf }, row)
        }
    }
}
