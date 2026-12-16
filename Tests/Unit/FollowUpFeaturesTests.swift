import XCTest
import SwiftUI
@testable import KatiKati

final class FollowUpFeaturesTests: XCTestCase {
    // 1
    func testUnifiedPaletteMatchesAllTokensAndKeepsOrder() {
        let entries = [
            PaletteEntry(id: "1", title: "Shelf Settings", subtitle: "Tags", kind: .setting, route: "settings.shelf"),
            PaletteEntry(id: "2", title: "Calendar", subtitle: "Meetings", kind: .page, route: "page.8"),
            PaletteEntry(id: "3", title: "Shelf", subtitle: "Files", kind: .page, route: "page.12")
        ]
        XCTAssertEqual(UnifiedPalette.search(entries, query: "").map(\.id), ["1", "2", "3"])
        XCTAssertEqual(UnifiedPalette.search(entries, query: "shelf tags").map(\.id), ["1"])
        XCTAssertEqual(UnifiedPalette.search(entries, query: "SHELF").map(\.id), ["1", "3"])
    }

    func testCommandBarReturnsPaletteRows() {
        let entry = PaletteEntry(id: "setting.shelf", title: "Shelf", subtitle: "Settings",
                                 kind: .setting, route: "shelf")
        let rows = CommandBarResults.build(query: "shelf", apps: [], usage: [:], running: [],
                                           paletteEntries: [entry])
        XCTAssertEqual(rows.first, .palette(entry))
    }

    // 2
    func testMeetingCountdownAndInbox() {
        let now = Date(timeIntervalSinceReferenceDate: 10_000)
        let active = MeetingSlot(id: "a", title: "Standup", start: now.addingTimeInterval(-300), end: now.addingTimeInterval(600))
        let next = MeetingSlot(id: "b", title: "Review", start: now.addingTimeInterval(600), end: now.addingTimeInterval(1200))
        let later = MeetingSlot(id: "c", title: "Later", start: now.addingTimeInterval(7200), end: now.addingTimeInterval(7800))
        let allDay = MeetingSlot(id: "d", title: "Holiday", start: now, end: now.addingTimeInterval(86_400), isAllDay: true)

        let soon = MeetingTimeline.next(in: [later, next, active, allDay], now: now)
        XCTAssertEqual(soon?.slot.id, "a")
        XCTAssertTrue(soon?.isActive == true)
        XCTAssertEqual(MeetingTimeline.shortLabel(soon!), "now")

        let inbox = MeetingTimeline.inbox([later, next, active, allDay], now: now)
        XCTAssertEqual(inbox.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(MeetingTimeline.inbox([later, next, active], now: now, limit: 2).map(\.id), ["a", "b"])
    }

    // 3
    func testOCRPrivacyExcludesAndPrunes() {
        var privacy = ShelfOCRPrivacy()
        XCTAssertTrue(privacy.allows("/tmp/a.pdf"))
        XCTAssertTrue(privacy.setExcluded(true, path: "/tmp/a.pdf"))
        XCTAssertFalse(privacy.allows("/tmp/a.pdf"))
        XCTAssertTrue(privacy.prune(keeping: []))
        XCTAssertTrue(privacy.allows("/tmp/a.pdf"))
        privacy.disabled = true
        XCTAssertFalse(privacy.allows("/tmp/b.pdf"))
    }

    // 4
    func testTapePolicyBlocksFullscreenAndMissionControl() {
        let settled = ShelfTapeContext(hasFullScreenApp: false, isMissionControl: false,
                                       isSpaceTransitioning: false, reduceMotion: false)
        XCTAssertTrue(ShelfTapePolicy.allowsScrolling(settled))
        XCTAssertTrue(ShelfTapePolicy.animatesFocus(settled))
        XCTAssertFalse(ShelfTapePolicy.allowsScrolling(ShelfTapeContext(hasFullScreenApp: true, isMissionControl: false,
                                                                       isSpaceTransitioning: false, reduceMotion: false)))
        XCTAssertFalse(ShelfTapePolicy.animatesFocus(ShelfTapeContext(hasFullScreenApp: false, isMissionControl: false,
                                                                      isSpaceTransitioning: false, reduceMotion: true)))

        let wheel = StripWheelScroll.Input(deltaX: 0, deltaY: -20, hasPreciseDeltas: true,
                                          isDirectionInverted: false, isOptionPressed: false)
        XCTAssertNotNil(ShelfTapePolicy.wheelStep(enabled: true, context: settled, input: wheel, overflow: 120))
        XCTAssertNil(ShelfTapePolicy.wheelStep(enabled: false, context: settled, input: wheel, overflow: 120))
        XCTAssertNil(ShelfTapePolicy.wheelStep(enabled: true, context: settled, input: wheel, overflow: 0))
        let fullscreen = ShelfTapeContext(hasFullScreenApp: true, isMissionControl: false,
                                          isSpaceTransitioning: false, reduceMotion: false)
        XCTAssertNil(ShelfTapePolicy.wheelStep(enabled: true, context: fullscreen, input: wheel, overflow: 120))
    }

    // 5
    func testPresetComparisonNamesEveryDifference() {
        let a = PresetSnapshot(preset: "A", expandedWidth: 600, expandedHeight: 300,
                               collapsedWidth: 200, collapsedHeight: 32, pages: ["home", "shelf"], hudOnlyExternal: false)
        var b = a
        b.expandedWidth = 640
        b.pages = ["home", "calendar"]
        let diff = PresetComparison.differences(before: a, after: b)
        XCTAssertEqual(diff.map(\.field), ["expandedWidth", "pages"])
        XCTAssertEqual(diff[1].before, "home,shelf")
        XCTAssertEqual(diff[1].after, "home,calendar")
        let data = try! JSONEncoder().encode(a)
        XCTAssertEqual(try! JSONDecoder().decode(PresetSnapshot.self, from: data), a)
    }

    // 6
    func testAccessibilityPlanFindsUnlabeledControls() {
        let controls = [
            AccessibleControl(id: "b", label: "Search"),
            AccessibleControl(id: "a", label: ""),
            AccessibleControl(id: "c", label: "Disabled", isEnabled: false)
        ]
        XCTAssertEqual(AccessibilityPlan.unlabeled(controls).map(\.id), ["a"])
        XCTAssertEqual(AccessibilityPlan.focusOrder(controls).map(\.id), ["a", "b"])
    }

    // 7
    func testShelfIntelligenceFindsDuplicatesAndCollections() {
        let files = [("a/Photo.png", 1000), ("b/Photo.png", 1000), ("c/Note.txt", 50), ("d/Big.mov", 30_000_000)]
        let duplicates = ShelfIntelligence.duplicates(files.map { (path: $0.0, size: Int64($0.1)) })
        XCTAssertEqual(duplicates.count, 1)
        XCTAssertEqual(duplicates[0].paths, ["a/Photo.png", "b/Photo.png"])
        XCTAssertEqual(ShelfIntelligence.filter(.duplicates, files: files.map { (path: $0.0, size: Int64($0.1)) }),
                       ["a/Photo.png", "b/Photo.png"])
        XCTAssertEqual(ShelfIntelligence.filter(.large, files: files.map { (path: $0.0, size: Int64($0.1)) }),
                       ["d/Big.mov"])
        XCTAssertEqual(ShelfIntelligence.filter(.recent, files: files.map { (path: $0.0, size: Int64($0.1)) }, limit: 2),
                       ["a/Photo.png", "b/Photo.png"])
    }

    func testDesktopQuickCaptureStoresImagePath() {
        var log = DesktopCaptureLog()
        XCTAssertNotNil(log.addImage(path: "/tmp/shot.png", text: "receipt"))
        XCTAssertEqual(log.entries.first?.imagePath, "/tmp/shot.png")
        XCTAssertEqual(log.entries.first?.text, "receipt")
    }

    // 8
    func testQuickCaptureInboxStoresTextAndImages() {
        var inbox = QuickCaptureInbox()
        let now = Date(timeIntervalSinceReferenceDate: 100)
        XCTAssertNotNil(inbox.addText("  remember this  ", now: now))
        XCTAssertNotNil(inbox.addImage(path: "/tmp/shot.png", text: "receipt total", now: now))
        XCTAssertNil(inbox.addText("   "))
        XCTAssertEqual(inbox.items.count, 2)
        XCTAssertEqual(inbox.items[0].kind, .image)
        XCTAssertEqual(inbox.search("receipt").count, 1)
        XCTAssertEqual(inbox.search("REMEMBER").count, 1)
        let data = try! JSONEncoder().encode(inbox)
        XCTAssertEqual(try! JSONDecoder().decode(QuickCaptureInbox.self, from: data), inbox)
    }

    // 9
    func testContextualPagePolicyUsesExplicitRules() {
        XCTAssertEqual(ContextualPagePolicy.page(for: "com.apple.Music", rules: ContextualPagePolicy.defaults), 3)
        XCTAssertNil(ContextualPagePolicy.page(for: "com.example.Unknown", rules: ContextualPagePolicy.defaults))
        XCTAssertNil(ContextualPagePolicy.page(for: "", rules: ContextualPagePolicy.defaults))
        XCTAssertEqual(NotchPagingPolicy.defaultPage(aiTurnActive: false, frontmostBundleID: "com.apple.Music"), .home)
        XCTAssertEqual(NotchPagingPolicy.defaultPage(
            aiTurnActive: false,
            frontmostBundleID: "com.example.Code",
            contextualRules: [ContextualPageRule(bundleID: "com.example.Code", pageID: 12)]), .shelf)
        XCTAssertEqual(NotchPagingPolicy.defaultPage(aiTurnActive: false, frontmostBundleID: "com.example.Unknown"), .home)
    }

    // 10
    func testEnergyModeRespectsReduceMotion() {
        XCTAssertTrue(EnergyMode.full.allowsMotion(reduceMotion: false))
        XCTAssertFalse(EnergyMode.low.allowsMotion(reduceMotion: false))
        XCTAssertFalse(EnergyMode.full.allowsMotion(reduceMotion: true))
        XCTAssertEqual(EnergyMode.low.suggestedInterval, 5)
    }

    // 11
    func testShelfUndoStoresAndPopsNewestEntry() {
        var history = ShelfUndoHistory()
        let item = ShelfItem(path: "/tmp/a", addedAt: Date(timeIntervalSinceReferenceDate: 1))
        history.record(ShelfUndoEntry(action: .remove, items: [item], tagLibrary: nil, date: Date()))
        XCTAssertTrue(history.canUndo)
        XCTAssertEqual(history.pop()?.items, [item])
        XCTAssertFalse(history.canUndo)
        XCTAssertNil(history.pop())
    }

    // 12
    func testPluginManifestValidationAndDeduplication() {
        let good = NotchPluginManifest(id: "com.example.weather", name: "Weather", version: "1.0",
                                       pageTitle: "Weather", widgetIDs: ["katikati.weather"])
        XCTAssertTrue(good.validate().isEmpty)
        let bad = NotchPluginManifest(id: "", name: "", version: "", pageTitle: "", widgetIDs: [""])
        XCTAssertEqual(Set(bad.validate()), [.blankID, .blankName, .blankVersion, .blankTitle, .invalidWidget])

        let data = [try! JSONEncoder().encode(good), try! JSONEncoder().encode(good)]
        XCTAssertEqual(NotchPluginManifest.accepted(from: data), [good])
    }

    // MARK: - App-layer paths (the code the screens call)

    @MainActor
    func testPaletteControllerPathIncludesSettingsPagesAndEmptyShelf() {
        let empty = FollowUpPaletteModel.entries(settings: SettingsTab.allCases, pages: NotchPage.allCases,
                                                 shelfPaths: [])
        XCTAssertTrue(empty.contains { $0.kind == .setting && $0.route == SettingsTab.shelf.rawValue })
        XCTAssertTrue(empty.contains { $0.kind == .page })
        XCTAssertFalse(empty.contains { $0.kind == .shelf })

        let withShelf = FollowUpPaletteModel.entries(settings: SettingsTab.allCases, pages: NotchPage.allCases,
                                                     shelfPaths: ["/tmp/Tape Report.txt"])
        let results = FollowUpPaletteModel.results(withShelf, query: "tape report")
        XCTAssertEqual(results.map(\.kind), [.shelf])
        XCTAssertEqual(FollowUpPaletteModel.results(withShelf, query: "no-such-row").count, 0)
    }

    struct TestAgendaEvent: FollowUpAgendaEvent {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
    }

    func testMeetingPanelPathEmptyAndPopulated() {
        let now = Date(timeIntervalSinceReferenceDate: 20_000)
        let active = TestAgendaEvent(id: "a", title: "Standup", start: now.addingTimeInterval(-60),
                                     end: now.addingTimeInterval(600), isAllDay: false)
        let next = TestAgendaEvent(id: "b", title: "Review", start: now.addingTimeInterval(900),
                                   end: now.addingTimeInterval(1800), isAllDay: false)
        let slots = FollowUpMeetingModel.slots(from: [active, next])
        XCTAssertEqual(slots.map(\.id), ["a", "b"])
        XCTAssertEqual(FollowUpMeetingModel.countdown(slots, now: now)?.slot.id, "a")
        XCTAssertEqual(FollowUpMeetingModel.inbox(slots, now: now).map(\.id), ["b"])

        XCTAssertNil(FollowUpMeetingModel.countdown([], now: now))
        XCTAssertTrue(FollowUpMeetingModel.inbox([], now: now).isEmpty)
    }

    @MainActor
    func testOCRStorePathPersistsPrivacyAndReturnsNilWhenEmpty() {
        let suite = "FollowUpOCR-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShelfOCRStore(defaults: defaults)
        XCTAssertNil(store.text(forPath: "/tmp/not-there.png"))

        store.setExcluded(true, path: "/tmp/private.png")
        let reloaded = ShelfOCRStore(defaults: defaults)
        XCTAssertFalse(reloaded.privacy.allows("/tmp/private.png"))
        XCTAssertTrue(reloaded.privacy.allows("/tmp/public.png"))

        reloaded.setDisabled(true)
        store.setDisabled(true)
        XCTAssertFalse(ShelfOCRStore(defaults: defaults).privacy.allows("/tmp/public.png"))
    }

    @MainActor
    func testTapeActionPathBlocksFullscreenAndMissionControl() {
        let wheel = StripWheelScroll.Input(deltaX: 0, deltaY: -30, hasPreciseDeltas: true,
                                          isDirectionInverted: false, isOptionPressed: false)
        let settled = FollowUpTapeModel.context(fullscreen: false, missionControl: false,
                                                transitioning: false, reduceMotion: false)
        XCTAssertNotNil(FollowUpTapeModel.step(enabled: true, context: settled, input: wheel, overflow: 100))
        XCTAssertNil(FollowUpTapeModel.step(enabled: false, context: settled, input: wheel, overflow: 100))

        let fullscreen = FollowUpTapeModel.context(fullscreen: true, missionControl: false,
                                                   transitioning: false, reduceMotion: false)
        let missionControl = FollowUpTapeModel.context(fullscreen: false, missionControl: true,
                                                       transitioning: false, reduceMotion: false)
        XCTAssertNil(FollowUpTapeModel.step(enabled: true, context: fullscreen, input: wheel, overflow: 100))
        XCTAssertNil(FollowUpTapeModel.step(enabled: true, context: missionControl, input: wheel, overflow: 100))
        XCTAssertFalse(ShelfTapePolicy.animatesFocus(fullscreen))
        XCTAssertFalse(ShelfTapePolicy.animatesFocus(missionControl))
    }

    @MainActor
    func testPresetCardPathComparesSameAndDifferentPresets() {
        let same = FollowUpPresetModel.compare(before: .full, after: .full)
        XCTAssertTrue(same.isEmpty)
        let changed = FollowUpPresetModel.compare(before: .full, after: .liquid)
        XCTAssertFalse(changed.isEmpty)
        XCTAssertTrue(changed.contains { $0.field == "expandedWidth" })
        XCTAssertEqual(FollowUpPresetModel.snapshot(for: .full).preset, NotchPresetRegistry.descriptor(for: .full)?.title ?? "full")
    }

    func testAccessibilityCatalogFromRealSurfacesHasNoUnlabeledControls() {
        XCTAssertFalse(FollowUpAccessibilityModel.controls.isEmpty)
        XCTAssertTrue(FollowUpAccessibilityModel.unlabeled.isEmpty)
        XCTAssertEqual(FollowUpAccessibilityModel.controls.count,
                       SettingsTab.allCases.count + NotchPage.visible().count)
    }

    func testShelfTrayPathEmptyAndFilters() {
        let rows = [
            FollowUpShelfRow(id: "1", path: "/a/Photo.png", isPinned: false, size: 100,
                             tagNames: ["Work"], text: nil),
            FollowUpShelfRow(id: "2", path: "/b/Photo.png", isPinned: false, size: 100,
                             tagNames: [], text: nil),
            FollowUpShelfRow(id: "3", path: "/c/Big.mov", isPinned: false, size: 30_000_000,
                             tagNames: [], text: nil)
        ]
        XCTAssertTrue(FollowUpShelfModel.visible([], collection: .all).isEmpty)
        XCTAssertEqual(FollowUpShelfModel.visible(rows, collection: .duplicates).map(\.id), ["1", "2"])
        XCTAssertEqual(FollowUpShelfModel.visible(rows, collection: .large).map(\.id), ["3"])
        XCTAssertEqual(FollowUpShelfModel.visible(rows, collection: .recent, query: "photo").map(\.id), ["1", "2"])
        XCTAssertEqual(FollowUpShelfModel.visible(rows, collection: .all, tagPaths: ["/a/Photo.png"]).map(\.id), ["1"])
        XCTAssertTrue(FollowUpShelfModel.visible(rows, collection: .all, query: "missing").isEmpty)
    }

    @MainActor
    func testQuickCaptureStorePersistsTextImageAndEmptyState() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("QuickCapture-\(UUID())")
        let url = dir.appendingPathComponent("capture.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = DesktopQuickCaptureStore(url: url)
        XCTAssertTrue(store.log.entries.isEmpty)

        store.add("  first note  ")
        store.addImage(path: "/tmp/shot.png", text: "receipt")
        let reloaded = DesktopQuickCaptureStore(url: url)
        XCTAssertEqual(reloaded.log.entries.count, 2)
        XCTAssertEqual(reloaded.log.entries[0].imagePath, "/tmp/shot.png")
        XCTAssertEqual(reloaded.log.entries[1].text, "first note")

        reloaded.delete(reloaded.log.entries[0].id)
        XCTAssertEqual(reloaded.log.entries.count, 1)
    }

    func testContextualNotchPathFallsBackWhenEmpty() {
        XCTAssertNil(ContextualPagePolicy.page(for: "", rules: ContextualPagePolicy.defaults))
        XCTAssertEqual(NotchPagingPolicy.defaultPage(aiTurnActive: false, frontmostBundleID: ""), .home)
        XCTAssertEqual(NotchPagingPolicy.defaultPage(aiTurnActive: false, frontmostBundleID: "com.apple.Music",
                                                     contextualRules: ContextualPagePolicy.defaults), .home)
        XCTAssertEqual(NotchPagingPolicy.defaultPage(aiTurnActive: false, frontmostBundleID: "com.example.Code",
                                                     contextualRules: [ContextualPageRule(bundleID: "com.example.Code", pageID: 12)]), .shelf)
    }

    func testEnergyCardPathPersistsAndDefaultsToBalanced() {
        let suite = "FollowUpEnergy-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(FollowUpEnergyModel.load(defaults: defaults), .balanced)
        FollowUpEnergyModel.save(.low, defaults: defaults)
        XCTAssertEqual(FollowUpEnergyModel.load(defaults: defaults), .low)
        XCTAssertEqual(FollowUpEnergyModel.pollingLabel(.low), "5s")
        defaults.set("invalid", forKey: FollowUpEnergyModel.key)
        XCTAssertEqual(FollowUpEnergyModel.load(defaults: defaults), .balanced)
    }

    @MainActor
    func testShelfUndoStorePathRestoresAndHandlesEmptyHistory() {
        let suite = "FollowUpUndo-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfUndo-\(UUID())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.txt")
        try? "a".write(to: file, atomically: true, encoding: .utf8)

        let store = ShelfStore(defaults: defaults)
        store.undoLastRemoval()
        XCTAssertFalse(store.canUndo)
        store.stash(paths: [file.path])
        store.remove(file.path)
        XCTAssertTrue(store.canUndo)
        store.undoLastRemoval()
        XCTAssertEqual(store.itemPaths, [file.path])
        store.undoLastRemoval()
        XCTAssertFalse(store.canUndo)
    }

    func testPluginCardPathImportsPersistsAndHandlesEmptyState() {
        let suite = "FollowUpPlugin-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(FollowUpPluginModel.load(defaults: defaults).isEmpty)

        let good = NotchPluginManifest(id: "com.example.weather", name: "Weather", version: "1.0",
                                       pageTitle: "Weather", widgetIDs: ["katikati.weather"])
        let bad = NotchPluginManifest(id: "", name: "", version: "", pageTitle: "", widgetIDs: [""])
        let imported = FollowUpPluginModel.importData([try! JSONEncoder().encode(good),
                                                       try! JSONEncoder().encode(bad)], defaults: defaults)
        XCTAssertEqual(imported.accepted, [good])
        XCTAssertEqual(imported.rejected, 1)
        XCTAssertEqual(FollowUpPluginModel.load(defaults: defaults), [good])
    }


}
