import XCTest

// TH-3b — the thaw:// bridge. The URL strings are the contract: they must match Thaw's documented
// actions exactly, and the settings mutators must be absent.

@MainActor
final class ThawBridgeTests: XCTestCase {
    func testEveryDocumentedActionHasTheDocumentedURL() {
        let expected: [ThawAction: String] = [
            .toggleHidden: "thaw://toggle-hidden",
            .toggleAlwaysHidden: "thaw://toggle-always-hidden",
            .search: "thaw://search",
            .toggleThawBar: "thaw://toggle-thawbar",
            .toggleApplicationMenus: "thaw://toggle-application-menus",
            .openSettings: "thaw://open-settings",
            .authorize: "thaw://authorize"
        ]
        XCTAssertEqual(Set(ThawAction.allCases), Set(expected.keys))
        for (action, url) in expected {
            XCTAssertEqual(action.url.absoluteString, url)
        }
    }

    func testTheSettingsWriteSurfaceIsNotExposed() {
        for action in ThawAction.allCases {
            let path = action.url.absoluteString
            XCTAssertFalse(path.hasPrefix("thaw://set"), "thaw://set needs Thaw's allow-list and signature")
            XCTAssertFalse(path.hasPrefix("thaw://toggle?"), "thaw://toggle needs Thaw's allow-list")
            XCTAssertFalse(path.hasPrefix("thaw://get"), "thaw://get needs Thaw's allow-list")
        }
        XCTAssertEqual(ThawBridge.actions.count, 7)
    }

    func testPerformFailsClosedWhenThawIsMissing() {
        var opened: [URL] = []
        let performed = ThawBridge.perform(.toggleHidden, workspace: .shared) { url in
            opened.append(url)
            return true
        }
        // On a machine without Thaw this must not open anything; with Thaw installed it opens the
        // documented URL. Both outcomes are asserted, so the test says which one happened.
        if performed {
            XCTAssertEqual(opened, [ThawAction.toggleHidden.url])
            XCTAssertTrue(ThawBridge.availability().isInstalled)
        } else {
            XCTAssertTrue(opened.isEmpty)
            XCTAssertFalse(ThawBridge.availability().isInstalled)
        }
    }

    func testOpenActionURLsAreWellFormed() {
        for action in ThawAction.allCases {
            XCTAssertEqual(action.url.scheme, "thaw")
            XCTAssertNotNil(action.url.host)
        }
        XCTAssertEqual(ThawBridge.downloadURL.absoluteString, "https://www.getthaw.app")
    }
}
