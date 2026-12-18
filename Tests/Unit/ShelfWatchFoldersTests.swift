import XCTest
@testable import KatiKati

final class ShelfWatchFoldersTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfWatchTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testListRoundTripsThroughDefaults() {
        let name = "ShelfWatchFolders.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(ShelfWatchFolders.load(defaults: defaults).isEmpty)
        let folders = ShelfWatchFolders.adding("/tmp/watch-a", to: [])
        ShelfWatchFolders.save(folders, defaults: defaults)
        XCTAssertEqual(ShelfWatchFolders.load(defaults: defaults).map(\.path), folders.map(\.path))
    }

    func testAddingNormalizesAndIgnoresDuplicates() {
        let folders = ShelfWatchFolders.adding("/tmp/watch-a/", to: [])
        XCTAssertEqual(folders.map(\.path), ["/tmp/watch-a"])
        let again = ShelfWatchFolders.adding("/tmp/watch-a", to: folders)
        XCTAssertEqual(again.count, 1, "watching the same folder twice would watch it twice")
    }

    func testAddingPastTheCapDropsTheOldest() {
        var folders: [ShelfWatchFolder] = []
        for index in 0..<ShelfWatchFolders.maxFolders {
            folders = ShelfWatchFolders.adding("/tmp/watch-\(index)", to: folders)
        }
        folders = ShelfWatchFolders.adding("/tmp/watch-new", to: folders)
        XCTAssertEqual(folders.count, ShelfWatchFolders.maxFolders)
        XCTAssertEqual(folders.last?.path, "/tmp/watch-new")
        XCTAssertFalse(folders.contains { $0.path == "/tmp/watch-0" })
    }

    func testRemovingByIdLeavesTheOthers() {
        let a = ShelfWatchFolder(path: "/tmp/a")
        let b = ShelfWatchFolder(path: "/tmp/b")
        XCTAssertEqual(ShelfWatchFolders.removing(a.id, from: [a, b]).map(\.path), ["/tmp/b"])
        XCTAssertEqual(ShelfWatchFolders.removing(UUID(), from: [a, b]).count, 2)
    }

    func testAdoptionSeesOnlyNewRegularFiles() throws {
        try "one".write(to: root.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        try "two".write(to: root.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)
        try "hidden".write(to: root.appendingPathComponent(".secret"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)

        let existing = Set([root.appendingPathComponent("old.txt").path])
        let fresh = ShelfWatchAdoption.newFiles(in: root, existingPaths: existing)
        XCTAssertEqual(fresh.map(\.lastPathComponent), ["new.txt"])
    }

    func testAdoptionRespectsThePerEventLimitInNameOrder() throws {
        for name in ["c.txt", "a.txt", "b.txt"] {
            try name.write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let fresh = ShelfWatchAdoption.newFiles(in: root, existingPaths: [], limit: 2)
        XCTAssertEqual(fresh.map(\.lastPathComponent), ["a.txt", "b.txt"])
    }

    func testAdoptionOfAMissingFolderIsEmpty() {
        let missing = root.appendingPathComponent("nope")
        XCTAssertTrue(ShelfWatchAdoption.newFiles(in: missing, existingPaths: []).isEmpty)
        XCTAssertTrue(ShelfWatchAdoption.newFiles(in: root, existingPaths: [], limit: 0).isEmpty)
    }

    func testDisplayNameIsTheLastPathComponent() {
        XCTAssertEqual(ShelfWatchFolder(path: "/Users/me/Screenshots").name, "Screenshots")
    }

    func testSmartShelfAutomationRulesMatchAndDedupeActions() {
        let rules = [
            ShelfAutomationRule(
                name: "Screenshots OCR + Tag",
                sourceFolder: "/Users/me/Screenshots",
                trayKind: .images,
                nameContains: "screenshot",
                actions: [.autoTag("Screenshots"), .runOCR]
            ),
            ShelfAutomationRule(
                name: "Large images pin + convert",
                trayKind: .images,
                minBytes: 1_000_000,
                actions: [.autoTag("Screenshots"), .pin, .convertToPNG]
            ),
        ]

        let actions = ShelfRuleEngine.matchingActions(
            forPath: "/Users/me/Screenshots/Screenshot 2026.heic",
            sourceFolder: "/Users/me/Screenshots",
            fileSize: 2_000_000,
            rules: rules
        )
        XCTAssertEqual(actions, [.autoTag("Screenshots"), .runOCR, .pin, .convertToPNG])

        // Hidden files and mismatched folders are skipped.
        XCTAssertTrue(ShelfRuleEngine.matchingActions(
            forPath: "/Users/me/Screenshots/.DS_Store",
            sourceFolder: "/Users/me/Screenshots",
            fileSize: 2_000_000,
            rules: rules
        ).isEmpty)
        XCTAssertEqual(ShelfRuleEngine.matchingActions(
            forPath: "/Users/me/Desktop/photo.heic",
            sourceFolder: "/Users/me/Desktop",
            fileSize: 500,
            rules: rules
        ), [])
    }
}
