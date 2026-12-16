import XCTest

// Phase 12 (2026-10-15) — the Settings window's tab strip is built straight from
// `SettingsTab.allCases` (`SettingsWindowController.toolbarDefaultItemIdentifiers`), so this list is
// the window's contract: drop a case and a page disappears; duplicate a raw value and two toolbar
// items share one identifier, so only one of them can ever highlight.
//
// `SettingsTab.swift` is dual-compiled, so this file needs no `import KatiKati` (same as
// `SettingsMetricsTests`).

final class SettingsTabTests: XCTestCase {
    func testEveryPageAppearsOnceAcrossEightSidebarGroups() {
        let groups = SettingsGroup.allCases
        XCTAssertEqual(groups.count, 8)
        let tabs = groups.flatMap(\.tabs)
        XCTAssertEqual(tabs.count, SettingsTab.allCases.count)
        XCTAssertEqual(Set(tabs), Set(SettingsTab.allCases))
        for tab in tabs { XCTAssertEqual(SettingsTab(rawValue: tab.rawValue), tab) }
        XCTAssertEqual(groups.first?.tabs.first, .general)
        XCTAssertEqual(groups.last, .experimental)
        XCTAssertEqual(SettingsGroup.sidebar.tabs, [.sideDeck, .edgeBars])
    }

    func testSmartHomeSitsBesideTheNotchItConfigures() {
        XCTAssertTrue(SettingsGroup.notch.tabs.contains(.smartHome))
        XCTAssertEqual(SettingsTab(rawValue: "smartHome"), .smartHome)
        XCTAssertEqual(SettingsTab.smartHome.title, "Smart Home")
        XCTAssertEqual(SettingsTab.smartHome.symbolName, "lightbulb.fill")
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "smart home").contains(.smartHome))
        XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: "Closed-Notch Pill").contains(.smartHome))
    }

    func testExistingRoutesKeepWorking() {
        XCTAssertEqual(SettingsTab(rawValue: "clipboard"), .clipboard)
        XCTAssertEqual(SettingsTab(rawValue: "tiling"), .tiling,
                       "a stored toolbar identifier must keep resolving after a split")
        XCTAssertEqual(SettingsTab(rawValue: "windowManagement"), .windowManagement)
        XCTAssertEqual(SettingsTab(rawValue: "missionControl"), .experimental)
        XCTAssertEqual(SettingsTab(rawValue: "mission-control"), .experimental)
        XCTAssertEqual(SettingsTab(rawValue: "experimental"), .experimental)
        XCTAssertEqual(SettingsTab(rawValue: "widgets"), .dockItems)
        XCTAssertEqual(SettingsTab(rawValue: "controlCenter"), .controlCenter)
        XCTAssertEqual(SettingsTab(rawValue: "notifications"), .notifications)
        // SD-8: the deck's page sits beside the Edge Bars it swaps edges with.
        XCTAssertEqual(SettingsTab(rawValue: "sideDeck"), .sideDeck)
        // §10: Music sits right after Weather in the Surfaces group.
        XCTAssertEqual(SettingsTab(rawValue: "music"), .music)
        XCTAssertEqual(SettingsTab.allCases[SettingsTab.allCases.firstIndex(of: .weather)! + 1], .music,
                       "Music sits after Weather")
        // MIG-4: retired canvas ownership tabs no longer resolve.
        XCTAssertNil(SettingsTab(rawValue: "wallpaper"))
        XCTAssertNil(SettingsTab(rawValue: "lockScreenWidgets"))
        XCTAssertNil(SettingsTab(rawValue: "liveMusicWallpaper"))
        // 2026-11 reorganization: Menu Bar, Shelf, AI Tracking elevated; Drawer folded into Launcher (DO-1 / DO-9).
        XCTAssertEqual(SettingsTab(rawValue: "menuBar"), .menuBar)
        XCTAssertEqual(SettingsTab(rawValue: "drawer"), .launcher)
        XCTAssertEqual(SettingsTab(rawValue: "appIcons"), .appIcons)
        XCTAssertEqual(SettingsTab(rawValue: "barWidgets"), .barWidgets)
        XCTAssertEqual(SettingsTab.dockItems.title, "Dock Layout")
        XCTAssertEqual(SettingsTab.appIcons.title, "Apps, Folders & Groups")
        XCTAssertEqual(SettingsTab.barWidgets.title, "Dock Widgets")
        XCTAssertEqual(SettingsTab.experimental.title, "Mission Control Overlay")
        XCTAssertEqual(SettingsTab(rawValue: "shelf"), .shelf)
        XCTAssertEqual(SettingsTab(rawValue: "drawerShelf"), .shelf)
        XCTAssertEqual(SettingsTab(rawValue: "aiTracking"), .aiTracking)
        XCTAssertEqual(SettingsTab(rawValue: "info"), .general, "Info maps back to General for compatibility")
        // 2026-11 input split: Shortcuts became Keyboard Shortcuts, and Keyboard, Mouse and
        // Quit & Close are pages of their own. The old identifier keeps opening the assignments page.
        XCTAssertEqual(SettingsTab(rawValue: "shortcuts"), .shortcuts,
                       "a stored identifier must keep resolving after the split")
        XCTAssertEqual(SettingsTab(rawValue: "keyboard"), .keyboard)
        // 2026-11 second split: the key visualizer left the crowded Keyboard page for its own.
        XCTAssertEqual(SettingsTab(rawValue: "keyVisualizer"), .keyVisualizer)
        XCTAssertEqual(SettingsTab(rawValue: "mouse"), .mouse)
        XCTAssertEqual(SettingsTab(rawValue: "mouseGestures"), .mouseGestures)
        XCTAssertEqual(SettingsTab(rawValue: "quitApps"), .quitApps)
        XCTAssertEqual(SettingsTab(rawValue: "quit"), .quitApps, "the short alias resolves to the page")
    }

    func testLegacyWindowManagementFollowsTheMovedSection() {
        XCTAssertEqual(SettingsTab.restored(rawValue: "windowManagement", legacyWindowSection: "hover"), .dockWindows)
        XCTAssertEqual(SettingsTab.restored(rawValue: "windowManagement", legacyWindowSection: "windows"), .maximize)
        XCTAssertEqual(SettingsTab.restored(rawValue: "windowManagement", legacyWindowSection: "snapping"), .tiling)
        XCTAssertEqual(SettingsTab.restored(rawValue: "windowManagement", legacyWindowSection: "invalid"), .windowManagement)
    }

    /// The rename that moved the tools off the launcher's page: the old identifier and the removed
    /// page must not resolve to anything, or a stale selection would point at the wrong page.
    func testTheOldLauncherAndAboutNamesAreGone() {
        XCTAssertNil(SettingsTab(rawValue: "launcherTools"))
        XCTAssertNil(SettingsTab(rawValue: "about"), "About is a card on General now, not a page")
        XCTAssertEqual(SettingsTab(rawValue: "launcher"), .launcher)
    }

    func testSidebarAndThemeTitlesAreDistinct() {
        let titles = SettingsGroup.allCases.map(\.title) + SettingsTab.allCases.map(\.title)
            + DockThemeStyle.presets.map(\.menuTitle) + ControlCenterGlassStyle.allCases.map(\.title)
            + LiveIslandSkin.allCases.map(\.title)
        XCTAssertEqual(Set(titles.map { $0.lowercased() }).count, titles.count)
    }

    /// The four input pages answer "keyboard, mouse, gestures, or hybrid?" in the sidebar; a rename
    /// that put two of them back under one name would make the split invisible.
    func testTheInputPagesNameTheirOwnDevice() {
        XCTAssertEqual(SettingsTab.shortcuts.title, "Shortcuts & Input")
        XCTAssertEqual(SettingsTab.keyboard.title, "Keyboard")
        XCTAssertEqual(SettingsTab.mouse.title, "Mouse")
        XCTAssertEqual(SettingsTab.mouseGestures.title, "Trackpad Gestures")
        XCTAssertEqual(SettingsTab.quitApps.title, "Focus & Quit Behavior")
        XCTAssertEqual(SettingsTab.keyVisualizer.title, "Key Visualizer")
        for tab in [SettingsTab.shortcuts, .keyboard, .keyVisualizer, .mouse, .mouseGestures, .quitApps] {
            XCTAssertFalse(tab.subtitle.isEmpty, "\(tab.rawValue) needs a subtitle like every other page")
        }
    }

    /// TH-4 honesty pass: the trimmed page keeps its search route, and the controls that were removed
    /// (reveal, rehide, Zen) must not be reachable from search any more.
    func testMenuBarThawSearchRoutesAndHasNoDeadRows() {
        for term in ["Thaw", "notch clearance", "groups", "profiles"] {
            XCTAssertTrue(SettingsSearchIndex.matchingTabs(for: term).contains(.menuBar),
                          "\(term) must still reach the Menu Bar & Thaw page")
        }
        for dead in ["Reveal on", "Hide again", "Zen Mode", "Hide the menu bar while presenting"] {
            XCTAssertFalse(SettingsSearchIndex.matchingTabs(for: dead).contains(.menuBar),
                           "\(dead) was removed from the page and must not be a search hit")
        }
    }

    func testEveryTabCanBeDrawn() {
        for tab in SettingsTab.allCases {
            XCTAssertFalse(tab.title.isEmpty, "\(tab.rawValue) has no title, so its toolbar item is blank")
            XCTAssertFalse(tab.symbolName.isEmpty, "\(tab.rawValue) has no icon")
            let h = tab.hue
            XCTAssertTrue([h.red, h.green, h.blue].allSatisfy { (0...1).contains($0) }, "\(tab.rawValue) hue out of range")
        }
    }
}
