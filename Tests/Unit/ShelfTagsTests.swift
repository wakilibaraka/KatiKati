import XCTest
@testable import KatiKati

final class ShelfTagsTests: XCTestCase {
    private var library = ShelfTagLibrary()

    override func setUp() {
        super.setUp()
        library = ShelfTagLibrary()
    }

    func testNamesAreTrimmedCaseInsensitivelyUniqueAndCapped() {
        let urgent = library.addTag(named: "  Urgent ")
        XCTAssertEqual(urgent?.name, "Urgent")
        XCTAssertNil(library.addTag(named: "urgent"), "same name in another case is the same tag")
        XCTAssertNil(library.addTag(named: "   "))
        for index in 0..<ShelfTagLibrary.maxTags + 2 {
            library.addTag(named: "tag-\(index)")
        }
        XCTAssertEqual(library.tags.count, ShelfTagLibrary.maxTags)
        XCTAssertEqual(library.tags.first?.name, "Urgent", "the cap never drops an existing tag")
    }

    func testLongNamesAreCutToTheLimit() {
        let tag = library.addTag(named: String(repeating: "a", count: 100))
        XCTAssertEqual(tag?.name.count, ShelfTagLibrary.maxNameLength)
    }

    func testAssignAndClearOneTagOnOnePath() throws {
        let tag = try XCTUnwrap(library.addTag(named: "Work"))
        let other = try XCTUnwrap(library.addTag(named: "Later"))
        library.setAssigned(true, tagID: tag.id, toPath: "/tmp/a.txt")
        library.setAssigned(true, tagID: other.id, toPath: "/tmp/a.txt")
        XCTAssertEqual(library.tags(forPath: "/tmp/a.txt").map(\.name), ["Work", "Later"])
        XCTAssertTrue(library.isAssigned(tag.id, toPath: "/tmp/a.txt/"))
        library.setAssigned(false, tagID: tag.id, toPath: "/tmp/a.txt")
        XCTAssertEqual(library.tags(forPath: "/tmp/a.txt").map(\.name), ["Later"])
        library.setAssigned(false, tagID: other.id, toPath: "/tmp/a.txt")
        XCTAssertTrue(library.tags(forPath: "/tmp/a.txt").isEmpty)
    }

    func testUnknownTagsCannotBeAssigned() {
        library.setAssigned(true, tagID: UUID(), toPath: "/tmp/a.txt")
        XCTAssertTrue(library.assignments.isEmpty)
    }

    func testPerItemCapKeepsTheFirstTags() throws {
        var ids: [UUID] = []
        for index in 0..<ShelfTagLibrary.maxTagsPerItem + 2 {
            ids.append(try XCTUnwrap(library.addTag(named: "t\(index)")).id)
        }
        for id in ids { library.setAssigned(true, tagID: id, toPath: "/tmp/a.txt") }
        XCTAssertEqual(library.tags(forPath: "/tmp/a.txt").count, ShelfTagLibrary.maxTagsPerItem)
    }

    func testRemovingATagStripsItsAssignments() throws {
        let tag = try XCTUnwrap(library.addTag(named: "Work"))
        let keep = try XCTUnwrap(library.addTag(named: "Keep"))
        library.setAssigned(true, tagID: tag.id, toPath: "/tmp/a.txt")
        library.setAssigned(true, tagID: keep.id, toPath: "/tmp/a.txt")
        XCTAssertTrue(library.removeTag(tag.id))
        XCTAssertFalse(library.removeTag(tag.id), "removing twice reports nothing to do")
        XCTAssertTrue(library.assignments.values.allSatisfy { !$0.contains(tag.id) })
        XCTAssertEqual(library.tags(forPath: "/tmp/a.txt").map(\.name), ["Keep"])
    }

    func testFilterKeepsShelfOrderAndOnlyTaggedPaths() throws {
        let work = try XCTUnwrap(library.addTag(named: "Work"))
        let paths = ["/tmp/a.txt", "/tmp/b.txt", "/tmp/c.txt"]
        library.setAssigned(true, tagID: work.id, toPath: "/tmp/c.txt")
        library.setAssigned(true, tagID: work.id, toPath: "/tmp/a.txt")
        XCTAssertEqual(library.filter(paths: paths, by: work.id), ["/tmp/a.txt", "/tmp/c.txt"])
        XCTAssertEqual(library.filter(paths: paths, by: nil), paths)
    }

    func testCountsReportOnlyTagsInUse() throws {
        let work = try XCTUnwrap(library.addTag(named: "Work"))
        _ = try XCTUnwrap(library.addTag(named: "Unused"))
        library.setAssigned(true, tagID: work.id, toPath: "/tmp/a.txt")
        XCTAssertEqual(library.counts(overPaths: ["/tmp/a.txt", "/tmp/b.txt"]), [work.id: 1])
    }

    func testPruningDropsAssignmentsForItemsThatLeftTheShelf() throws {
        let work = try XCTUnwrap(library.addTag(named: "Work"))
        library.setAssigned(true, tagID: work.id, toPath: "/tmp/a.txt")
        library.setAssigned(true, tagID: work.id, toPath: "/tmp/gone.txt")
        XCTAssertTrue(library.prune(keepingPaths: ["/tmp/a.txt"]))
        XCTAssertEqual(Array(library.assignments.keys), ["/tmp/a.txt"])
        XCTAssertFalse(library.prune(keepingPaths: ["/tmp/a.txt"]))
    }

    func testLibraryRoundTripsThroughDefaults() throws {
        let name = "ShelfTags.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let tag = try XCTUnwrap(library.addTag(named: "Work"))
        library.setAssigned(true, tagID: tag.id, toPath: "/tmp/a.txt")
        library.save(defaults: defaults)
        let loaded = ShelfTagLibrary.load(defaults: defaults)
        XCTAssertEqual(loaded, library)
        XCTAssertEqual(loaded.tags(forPath: "/tmp/a.txt").map(\.name), ["Work"])
    }

    func testMalformedStoredLibraryLoadsEmpty() {
        let name = "ShelfTags.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data("not json".utf8), forKey: ShelfTagLibrary.defaultsKey)
        XCTAssertTrue(ShelfTagLibrary.load(defaults: defaults).isEmpty)
    }
}
