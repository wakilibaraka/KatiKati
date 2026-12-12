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

    func testPerformRefusesAHandlerThatIsNotThaw() throws {
        var opened: [URL] = []
        // Calculator exists on every supported macOS; its bundle id is never Thaw's.
        let other = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        let performed = ThawBridge.perform(
            .toggleHidden,
            resolveHandler: { _ in other },
            opener: { opened.append($0); return true })

        XCTAssertTrue(ThawBridge.availability().isInstalled,
                      "this case needs Thaw installed, otherwise the availability guard answers first")
        XCTAssertFalse(performed, "a foreign thaw:// handler must never receive the action")
        XCTAssertTrue(opened.isEmpty)
    }

    func testPerformRefusesWhenNothingResolvesTheScheme() {
        var opened: [URL] = []
        let performed = ThawBridge.perform(
            .toggleHidden,
            resolveHandler: { _ in nil },
            opener: { opened.append($0); return true })

        XCTAssertTrue(ThawBridge.availability().isInstalled)
        XCTAssertFalse(performed)
        XCTAssertTrue(opened.isEmpty)
    }

    func testPerformOpensOnlyAfterTheHandlerResolvesToThaw() throws {
        let bundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("ThawHandler-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents"),
                                                withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundle) }
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.stonerl.Thaw",
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"))

        var opened: [URL] = []
        let performed = ThawBridge.perform(
            .toggleHidden,
            resolveHandler: { _ in bundle },
            opener: { opened.append($0); return true })

        XCTAssertTrue(performed)
        XCTAssertEqual(opened, [ThawAction.toggleHidden.url])
    }

    func testOpenActionURLsAreWellFormed() {
        for action in ThawAction.allCases {
            XCTAssertEqual(action.url.scheme, "thaw")
            XCTAssertNotNil(action.url.host)
        }
        XCTAssertEqual(ThawBridge.downloadURL.absoluteString, "https://www.getthaw.app")
    }
}
