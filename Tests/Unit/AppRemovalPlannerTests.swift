import XCTest
@testable import KatiKati

final class AppRemovalPlannerTests: XCTestCase {

    func testUninstallTargetsTheBundle() {
        let plan = AppRemovalPlanner.plan(bundleID: "com.x.Y", name: "Y", appPath: "/Applications/Y.app", removal: .uninstall)
        XCTAssertEqual(plan.paths, ["/Applications/Y.app"])
        XCTAssertTrue(AppRemoval.uninstall.needsQuitFirst)
    }

    func testDeleteDataFiltersToExisting() {
        let home = "/Users/me"
        let candidates = AppRemovalPlanner.dataPaths(bundleID: "com.x.Y", name: "Y", home: home)
        XCTAssertTrue(candidates.contains("\(home)/Library/Caches/com.x.Y"))
        XCTAssertTrue(candidates.contains("\(home)/Library/Preferences/com.x.Y.plist"))

        let existing = Set([candidates[0], candidates[2]])
        let plan = AppRemovalPlanner.plan(bundleID: "com.x.Y", name: "Y", appPath: "/Applications/Y.app",
                                          removal: .deleteData, home: home, exists: { existing.contains($0) })
        XCTAssertEqual(plan.paths, [candidates[0], candidates[2]])
    }

    @MainActor
    func testTrashRevalidatesReviewedPathsAndRejectsUnplannedPaths() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let caches = home.appendingPathComponent("Library/Caches")
        let candidate = caches.appendingPathComponent("com.x.Y")
        let unrelated = home.appendingPathComponent("Library/unrelated")
        let documents = home.appendingPathComponent("Documents")
        let external = documents.appendingPathComponent("com.x.Y")
        for directory in [candidate, unrelated, external] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: home) }
        var plan = AppRemovalPlanner.plan(bundleID: "com.x.Y", name: "Y", appPath: "", removal: .deleteData,
                                          home: home.path, exists: { fm.fileExists(atPath: $0) })
        XCTAssertEqual(plan.paths, [candidate.path])
        try fm.removeItem(at: caches)
        try fm.createSymbolicLink(at: caches, withDestinationURL: documents)
        plan.paths.append(unrelated.path)

        XCTAssertEqual(AppRemovalService.perform(plan, home: home), 0)
        XCTAssertTrue(fm.fileExists(atPath: external.path))
        XCTAssertTrue(fm.fileExists(atPath: unrelated.path))
    }

    func testDeleteDataWithNothingOnDiskIsEmpty() {
        let plan = AppRemovalPlanner.plan(bundleID: "com.x.Y", name: "Y", appPath: "/Applications/Y.app",
                                          removal: .deleteData, exists: { _ in false })
        XCTAssertTrue(plan.paths.isEmpty)
    }

    func testDeleteDataRejectsEmptyAndTraversalTargets() {
        for (bundleID, name) in [("", "App"), ("..", "App"), ("com.x/../../", "App"), ("com.x.App", "../") ] {
            XCTAssertTrue(AppRemovalPlanner.dataPaths(bundleID: bundleID, name: name, home: "/Users/me").isEmpty,
                          "unsafe identity must never produce Trash candidates: \(bundleID), \(name)")
        }
    }
}

/// MB-11: the opt-in Uninstaller's catalogue.
final class UninstallerCatalogTests: XCTestCase {
    private func app(_ id: String, _ name: String, _ path: String, added: TimeInterval = 0) -> LauncherApp {
        LauncherApp(bundleID: id, name: name, path: path, installedAt: Date(timeIntervalSince1970: added))
    }

    func testSystemBundlesAreNeverOffered() {
        let entries = UninstallerCatalog.entries(from: [
            app("com.apple.Safari", "Safari", "/System/Applications/Safari.app"),
            app("com.x.Y", "Y", "/Applications/Y.app"),
        ])
        XCTAssertEqual(entries.map(\.bundleID), ["com.x.Y"])
    }

    func testOneEntryPerBundleAndTheShortestPathWins() {
        let entries = UninstallerCatalog.entries(from: [
            app("com.x.Y", "Y", "/Users/me/Downloads/Y.app"),
            app("com.x.Y", "Y", "/Applications/Y.app"),
        ])
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.path, "/Applications/Y.app")
    }

    func testSortedByNameAndSearchableByBundle() {
        let entries = UninstallerCatalog.entries(from: [
            app("com.x.Z", "Zeta", "/Applications/Zeta.app"),
            app("com.x.A", "alpha", "/Applications/alpha.app"),
        ])
        XCTAssertEqual(entries.map(\.name), ["alpha", "Zeta"])
        XCTAssertEqual(UninstallerCatalog.filter(entries, query: "com.x.Z").map(\.name), ["Zeta"])
        XCTAssertEqual(UninstallerCatalog.filter(entries, query: "  ").count, 2)
    }

    func testTrashBoundaryRejectsSymlinkedLibraryAndIntermediateDirectories() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let library = home.appendingPathComponent("Library")
        let documents = home.appendingPathComponent("Documents")
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        try fm.createDirectory(at: documents.appendingPathComponent("com.x.Y"), withIntermediateDirectories: true)
        let caches = library.appendingPathComponent("Caches")
        try fm.createSymbolicLink(at: caches, withDestinationURL: documents)
        XCTAssertFalse(AppRemovalPlanner.isSafeDataPath(caches.appendingPathComponent("com.x.Y"), home: home))

        try fm.removeItem(at: library)
        try fm.createSymbolicLink(at: library, withDestinationURL: documents)
        XCTAssertFalse(AppRemovalPlanner.isSafeDataPath(library.appendingPathComponent("com.x.Y"), home: home))
    }

    func testBoundaryCheckRejectsSymlinkEscapingAllowedRoot() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("katikati-boundary-\(UUID().uuidString)", isDirectory: true)
        let allowed = base.appendingPathComponent("Library", isDirectory: true)
        let outside = base.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: allowed, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }

        let safeChild = allowed.appendingPathComponent("Caches/app", isDirectory: true)
        try fm.createDirectory(at: safeChild, withIntermediateDirectories: true)
        XCTAssertTrue(AppRemovalPlanner.isWithinAllowedBoundary(safeChild, allowedRoots: [allowed]))
        XCTAssertFalse(AppRemovalPlanner.isWithinAllowedBoundary(allowed, allowedRoots: [allowed]), "must not trash root itself")

        let escapingSymlink = allowed.appendingPathComponent("EscapingCache")
        try fm.createSymbolicLink(at: escapingSymlink, withDestinationURL: outside)
        XCTAssertFalse(AppRemovalPlanner.isWithinAllowedBoundary(escapingSymlink, allowedRoots: [allowed]))
    }
}
