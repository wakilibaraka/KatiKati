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

    func testRowContentSearchIndexesMovedAndNestedSettings() {
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Detached Capsule").contains(.dockItems))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Left Wing").contains(.dockItems))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Lock Screen Card").contains(.lockScreenWidgets))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Album Art Wallpaper").contains(.liveMusicWallpaper))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Mission Control").contains(.experimental))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "F2 Rename").contains(.keyboard))
    }

    func testAliasesAndTyposOpenTheExpectedPage() {
        let cases: [(String, SettingsTab)] = [
            ("taskbar", .dockItems), ("alt-tab", .windowManagement), ("tilling", .tiling),
            ("notsh", .notch), ("swicher", .windowManagement), ("wingz", .dockItems),
            ("locksreen", .lockScreenWidgets), ("Spotlight", .commandBar)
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
}
