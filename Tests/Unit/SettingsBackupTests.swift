import XCTest

/// 设置备份的纯模型：哪些键进哪个分类、值如何无损往返、备份文件如何解码与过滤。
final class SettingsBackupTests: XCTestCase {

    // MARK: - 分类

    func testBarKeysAreBarAndLauncher() {
        XCTAssertEqual(SettingsBackupKeys.category(of: "keptAppBundleIDsV3"), .barAndLauncher)
        XCTAssertEqual(SettingsBackupKeys.category(of: "pinnedFolderPaths"), .barAndLauncher)
        XCTAssertEqual(SettingsBackupKeys.category(of: "com.katikati.layout.mode"), .barAndLauncher)
        XCTAssertEqual(SettingsBackupKeys.category(of: "com.katikati.launcher.order"), .barAndLauncher)
    }

    func testOtherKatiKatiKeysAreSettings() {
        XCTAssertEqual(SettingsBackupKeys.category(of: "com.katikati.notch.enabled"), .settingsAndShortcuts)
        XCTAssertEqual(SettingsBackupKeys.category(of: "com.katikati.commandbar.hotkey"), .settingsAndShortcuts)
    }

    func testStampsMigrationsAndWelcomeAreExcluded() {
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.migration.dockV2"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.hasSeenWelcome"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.notch.intro.stamp"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.weather.cache"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.menuBarHub.evolutions"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.menuBarHub.schedules"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.mediaResolver.tool"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.torrent.enginePath"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.commandbar.custom"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.launcher.scripts.enabled"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.windowStash.entries"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.launchAtLogin"))
    }

    func testSecretLookingKeysAreExcludedEverywhere() {
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.ai.apiKey"))
        XCTAssertNil(SettingsBackupKeys.category(of: "com.katikati.tools.GitHubToken"))
        XCTAssertNil(SettingsBackupKeys.category(of: "keptAppBundleIDsV3.password"))
    }

    func testForeignKeysAreNotOurs() {
        XCTAssertNil(SettingsBackupKeys.category(of: "NSWindow Frame Foo"))
        XCTAssertNil(SettingsBackupKeys.category(of: "AppleLanguages"))
    }

    func testKeysSelectionFiltersByCategoryAndSorts() {
        let all = ["com.katikati.notch.enabled", "keptAppBundleIDsV3", "AppleLanguages", "com.katikati.layout.mode"]
        XCTAssertEqual(SettingsBackupKeys.keys(in: [.barAndLauncher], from: all),
                       ["com.katikati.layout.mode", "keptAppBundleIDsV3"])
        XCTAssertEqual(SettingsBackupKeys.keys(in: [.settingsAndShortcuts], from: all), ["com.katikati.notch.enabled"])
        XCTAssertTrue(SettingsBackupKeys.keys(in: [.tasks], from: all).isEmpty)
    }

    // MARK: - 值往返

    func testValueRoundTripKeepsTypes() throws {
        let date = Date(timeIntervalSinceReferenceDate: 1234)
        let values: [BackupValue] = [
            .string("a"), .integer(3), .double(1.5), .bool(true), .date(date), .data(Data([1, 2, 3])),
            .array([.integer(1), .string("x")]), .dictionary(["k": .bool(false)]),
        ]
        for value in values {
            let data = try JSONEncoder().encode(value)
            XCTAssertEqual(try JSONDecoder().decode(BackupValue.self, from: data), value)
        }
    }

    func testIntegerAndBoolStayDistinctFromPropertyList() {
        XCTAssertEqual(BackupValue(propertyList: NSNumber(value: true)), .bool(true))
        XCTAssertEqual(BackupValue(propertyList: NSNumber(value: 7)), .integer(7))
        XCTAssertEqual(BackupValue(propertyList: NSNumber(value: 1.5)), .double(1.5))
        XCTAssertEqual(BackupValue(propertyList: ["a", "b"]), .array([.string("a"), .string("b")]))
    }

    func testUnsupportedPropertyListIsRejectedWholesale() {
        XCTAssertNil(BackupValue(propertyList: ["ok", NSObject()]))
        XCTAssertNil(BackupValue(propertyList: ["k": NSObject()]))
    }

    func testUnknownValueTypeFailsToDecode() {
        let json = Data(#"{"type":"mystery","value":1}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(BackupValue.self, from: json))
    }

    // MARK: - 文件

    private func sample() -> SettingsBackupFile {
        SettingsBackupFile(
            appVersion: "1.0", created: Date(timeIntervalSinceReferenceDate: 10),
            categories: [.settingsAndShortcuts, .barAndLauncher, .tasks],
            defaults: [
                "com.katikati.notch.enabled": .bool(true),
                "keptAppBundleIDsV3": .array([.string("com.apple.Safari")]),
                "com.katikati.migration.x": .bool(true),
                "AppleLanguages": .array([.string("en")]),
            ],
            files: ["tasks.json": Data("[]".utf8), "../evil": Data([0]), "Notes/a": Data([1])])
    }

    func testEncodeDecodeRoundTrip() throws {
        let file = sample()
        XCTAssertEqual(try SettingsBackupFile.decode(file.encoded()), file)
    }

    func testGarbageIsNotABackup() {
        XCTAssertThrowsError(try SettingsBackupFile.decode(Data("hello".utf8))) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .notABackup)
        }
        XCTAssertThrowsError(try SettingsBackupFile.decode(Data(#"{"format":1}"#.utf8))) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .notABackup)
        }
    }

    func testNewerFormatIsRefused() {
        XCTAssertThrowsError(try SettingsBackupFile.decode(Data(#"{"format":99}"#.utf8))) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .newerFormat(99))
        }
    }

    func testRestorableDefaultsDropsExcludedForeignAndUntickedKeys() {
        let all = sample().restorableDefaults(categories: [.settingsAndShortcuts, .barAndLauncher])
        XCTAssertEqual(Set(all.keys), ["com.katikati.notch.enabled", "keptAppBundleIDsV3"])
        let barOnly = sample().restorableDefaults(categories: [.barAndLauncher])
        XCTAssertEqual(Set(barOnly.keys), ["keptAppBundleIDsV3"])
    }

    func testRestorableDefaultsIgnoresCategoriesTheFileDoesNotHold() {
        var file = sample()
        file.categories = [.settingsAndShortcuts]
        XCTAssertTrue(file.restorableDefaults(categories: [.barAndLauncher]).isEmpty)
    }

    func testRestorableFilesOnlyTickedAndSafe() {
        let tasks = sample().restorableFiles(categories: [.tasks, .notes])
        XCTAssertEqual(Set(tasks.keys), ["tasks.json"], "notes is not in the file's categories; ../evil is unsafe")
        XCTAssertTrue(sample().restorableFiles(categories: [.settingsAndShortcuts]).isEmpty)
    }

    func testSafeFileNames() {
        XCTAssertTrue(SettingsBackupFile.isSafeFileName("tasks.json"))
        XCTAssertTrue(SettingsBackupFile.isSafeFileName("Notes/abc.enc"))
        for bad in ["", "/etc/passwd", "../x", "a/../b", "a//b", "./a", "a\\b"] {
            XCTAssertFalse(SettingsBackupFile.isSafeFileName(bad), bad)
        }
    }

    func testFileCategories() {
        XCTAssertEqual(SettingsBackupFile.category(ofFile: "tasks.json"), .tasks)
        XCTAssertEqual(SettingsBackupFile.category(ofFile: "desktop-boxes.json"), .settingsAndShortcuts)
        XCTAssertEqual(SettingsBackupKeys.category(of: DesktopCanvasConfig.enabledKey), .settingsAndShortcuts)
        XCTAssertEqual(SettingsBackupFile.category(ofFile: "Notes/x"), .notes)
        XCTAssertNil(SettingsBackupFile.category(ofFile: "other.bin"))
        XCTAssertNil(SettingsBackupFile.category(ofFile: "note.key"), "a backup must never replace the notes key")
        XCTAssertEqual(SettingsBackupFile.category(ofFile: "screen-time.json"), .settingsAndShortcuts)
        XCTAssertEqual(SettingsBackupFile.category(ofFile: "profiles.json"), .barAndLauncher)
        XCTAssertEqual(WindowLayoutMemory.fileName, "window-layouts.json")
        XCTAssertEqual(SettingsBackupFile.category(ofFile: WindowLayoutMemory.fileName), .settingsAndShortcuts)
    }

    func testWriteSafetyBackupCreatesDistinctFilesWithinSameSecond() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let suite = "com.katikati.test.sb.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = SettingsBackupService(
            defaults: defaults,
            domainName: suite,
            supportDirectory: dir.appendingPathComponent("support", isDirectory: true),
            appVersion: "1.0",
            now: { fixedNow }
        )
        let first = try service.writeSafetyBackup(categories: [.settingsAndShortcuts], notesPassword: nil)
        let second = try service.writeSafetyBackup(categories: [.settingsAndShortcuts], notesPassword: nil)
        XCTAssertNotEqual(first.path, second.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }
}

/// 10.3 — the round trip and the compatibility promises: a backup this build writes restores
/// value-for-value, and a file from a *newer* build (format, category or value type) is refused before
/// anything is changed instead of being half-applied.
final class SettingsBackupCompatibilityTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var dir: URL!

    override func setUpWithError() throws {
        suiteName = "katikati.backup.compat.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: dir)
    }

    private func service() -> SettingsBackupService {
        SettingsBackupService(defaults: defaults, domainName: suiteName, supportDirectory: dir, appVersion: "1.0")
    }

    private var allCategories: Set<BackupCategory> { [.settingsAndShortcuts, .barAndLauncher, .tasks] }

    func testRoundTripThroughDiskPreservesEveryValueTypeAndFile() throws {
        let reference = Date(timeIntervalSinceReferenceDate: 800_000_000)
        defaults.set(true, forKey: "com.katikati.notch.enabled")
        defaults.set(42, forKey: "com.katikati.launcher.columns")
        defaults.set(0.25, forKey: "com.katikati.hover.factor")
        defaults.set("markdown", forKey: "com.katikati.layout.scratchpadFormat")
        defaults.set(reference, forKey: "com.katikati.storage.lastOpenedAt")
        defaults.set(Data([0, 1, 2, 255]), forKey: "com.katikati.windowStash.geometry")
        defaults.set(["a", "b"], forKey: "keptAppBundleIDsV3")
        defaults.set(["left": 1, "right": 2], forKey: "com.katikati.widgets.placement")
        let tasks = Data(#"[{"id":"t1","title":"Round trip"}]"#.utf8)
        let boxes = Data(#"[{"id":"box"}]"#.utf8)
        try tasks.write(to: dir.appendingPathComponent("tasks.json"))
        try boxes.write(to: dir.appendingPathComponent("desktop-boxes.json"))

        let url = dir.appendingPathComponent("round-trip.katikati")
        try service().export(categories: allCategories, to: url)

        defaults.removePersistentDomain(forName: suiteName)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("tasks.json"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("desktop-boxes.json"))
        let summary = try service().restore(from: url, categories: allCategories)

        XCTAssertEqual(defaults.object(forKey: "com.katikati.notch.enabled") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "com.katikati.launcher.columns") as? Int, 42)
        XCTAssertEqual(defaults.object(forKey: "com.katikati.hover.factor") as? Double, 0.25)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.scratchpadFormat"), "markdown")
        XCTAssertEqual(defaults.object(forKey: "com.katikati.storage.lastOpenedAt") as? Date, reference)
        XCTAssertEqual(defaults.data(forKey: "com.katikati.windowStash.geometry"), Data([0, 1, 2, 255]))
        XCTAssertEqual(defaults.stringArray(forKey: "keptAppBundleIDsV3"), ["a", "b"])
        XCTAssertEqual(defaults.dictionary(forKey: "com.katikati.widgets.placement") as? [String: Int], ["left": 1, "right": 2])
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("tasks.json")), tasks)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("desktop-boxes.json")), boxes)
        XCTAssertEqual(summary.filesWritten, 2)
    }

    func testNewerFormatIsRefusedBeforeAnythingChanges() throws {
        defaults.set("current", forKey: "com.katikati.layout.mode")
        let newer = Data(#"{"format":99,"appVersion":"9.9","created":0,"categories":["settingsAndShortcuts"],"defaults":{},"files":{},"notesPasswordProtected":false}"#.utf8)
        XCTAssertThrowsError(try SettingsBackupFile.decode(newer)) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .newerFormat(99))
        }
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "current", "nothing applied")
        XCTAssertFalse(FileManager.default.fileExists(atPath: service().backupsDirectory.path), "no safety copy either")
    }

    func testAnUnknownCategoryFromANewerBuildIsRefusedWhole() {
        defaults.set("current", forKey: "com.katikati.layout.mode")
        let futureCategory = Data(#"{"format":1,"appVersion":"9.9","created":0,"categories":["futureCategory"],"defaults":{},"files":{},"notesPasswordProtected":false}"#.utf8)
        XCTAssertThrowsError(try SettingsBackupFile.decode(futureCategory)) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .notABackup)
        }
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "current")
    }

    func testAnUnknownValueTypeFromANewerBuildIsRefusedWhole() {
        defaults.set("current", forKey: "com.katikati.layout.mode")
        let futureValue = Data(#"{"format":1,"appVersion":"9.9","created":0,"categories":["settingsAndShortcuts"],"defaults":{"com.katikati.future":{"type":"decimal","value":"1"}},"files":{},"notesPasswordProtected":false}"#.utf8)
        XCTAssertThrowsError(try SettingsBackupFile.decode(futureValue)) {
            XCTAssertEqual($0 as? SettingsBackupFile.DecodeError, .notABackup)
        }
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "current")
    }

    func testUnknownFilesAndForeignKeysAreDroppedWhileKnownOnesApply() throws {
        defaults.set("old", forKey: "com.katikati.layout.mode")
        let file = SettingsBackupFile(
            appVersion: "1.0",
            categories: [.barAndLauncher],
            defaults: ["com.katikati.layout.mode": .string("new"), "someone.else.key": .string("x")],
            files: ["future.json": Data([1])])
        let summary = try service().restore(file, categories: [.barAndLauncher])
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "new")
        XCTAssertNil(defaults.object(forKey: "someone.else.key"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("future.json").path))
        XCTAssertEqual(summary.filesWritten, 0)
    }

    func testAnUnknownPresetIDFromANewerBuildFallsBackInsteadOfBlank() {
        XCTAssertNil(NotchPresetID(storedValue: "presetFromTheFuture"))
        XCTAssertEqual(NotchPresetID(storedValue: "superGlass"), .dynamicIsland, "documented legacy alias")
        let resolved = NotchPresetRegistry.resolve(
            display: "Built-in Retina Display",
            displayUUID: "UUID-1",
            fallback: .full,
            overrides: ["UUID-1": "presetFromTheFuture", "Built-in Retina Display": "alsoFromTheFuture"])
        XCTAssertEqual(resolved, .full, "an unreadable override never wins")
    }

    func testMergeKeepsLocalKeysTheBackupDoesNotMention() throws {
        defaults.set("local", forKey: "com.katikati.layout.mode")
        defaults.set("local-extra", forKey: "com.katikati.layout.extra")
        let file = SettingsBackupFile(appVersion: "1.0", categories: [.barAndLauncher],
                                      defaults: ["com.katikati.layout.mode": .string("imported")])
        let summary = try service().merge(file, categories: [.barAndLauncher])
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.mode"), "imported")
        XCTAssertEqual(defaults.string(forKey: "com.katikati.layout.extra"), "local-extra")
        XCTAssertEqual(summary.defaultsRemoved, 0)
    }
}
