import XCTest
@testable import KatiKati

final class ShelfSearchTests: XCTestCase {
    private let documents = [
        ShelfSearchDocument(path: "/tmp/a.txt", name: "Quarterly report.txt", tagNames: ["Work"]),
        ShelfSearchDocument(path: "/tmp/b.png", name: "Screenshot.png", tagNames: [], text: "Invoice #4021\nTotal due 12 May"),
        ShelfSearchDocument(path: "/tmp/c.pdf", name: "café-menu.pdf", tagNames: ["Later"], text: "Café menu"),
    ]

    func testAnEmptyOrWhitespaceQueryReturnsEverythingInShelfOrder() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "").map(\.path), documents.map(\.path))
        XCTAssertEqual(ShelfSearch.filter(documents, query: "   \n\t ").map(\.path), documents.map(\.path))
    }

    func testNameMatchingIgnoresCaseWidthAndDiacritics() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "QUARTERLY").map(\.path), ["/tmp/a.txt"])
        XCTAssertEqual(ShelfSearch.filter(documents, query: "cafe").map(\.path), ["/tmp/c.pdf"], "café folds to cafe")
        XCTAssertEqual(ShelfSearch.filter(documents, query: "ＳＣＲＥＥＮ").map(\.path), ["/tmp/b.png"], "full-width folds")
    }

    func testEveryTokenMustMatch() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "report work").map(\.path), ["/tmp/a.txt"])
        XCTAssertTrue(ShelfSearch.filter(documents, query: "report later").isEmpty, "no single document has both tokens")
        XCTAssertTrue(ShelfSearch.filter(documents, query: "report screenshot").isEmpty)
    }

    func testTagsAreSearchable() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "later").map(\.path), ["/tmp/c.pdf"])
        XCTAssertEqual(ShelfSearch.filter(documents, query: "WORK").map(\.path), ["/tmp/a.txt"])
    }

    func testOCRTextIsSearchableButOnlyWhenItHasBeenRead() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "invoice").map(\.path), ["/tmp/b.png"])
        XCTAssertEqual(ShelfSearch.filter(documents, query: "4021").map(\.path), ["/tmp/b.png"])
        XCTAssertTrue(ShelfSearch.filter(documents, query: "invoice quarterly").isEmpty, "tokens cannot span documents")
        var noText = documents
        noText[1].text = nil
        XCTAssertTrue(ShelfSearch.filter(noText, query: "invoice").isEmpty)
    }

    func testAMatchFromEachSourceWorksTogether() {
        XCTAssertEqual(ShelfSearch.filter(documents, query: "menu café").map(\.path), ["/tmp/c.pdf"])
        XCTAssertEqual(ShelfSearch.filter(documents, query: "screenshot screenshot.png").map(\.path), ["/tmp/b.png"])
    }

    func testIndexedTextIsTrimmedCappedAndEmptyBecomesNil() {
        XCTAssertNil(ShelfSearch.indexedText(nil))
        XCTAssertNil(ShelfSearch.indexedText("  \n "))
        XCTAssertEqual(ShelfSearch.indexedText("  hello \n"), "hello")
        let long = String(repeating: "a", count: ShelfSearch.maxTextCharacters + 40)
        XCTAssertEqual(ShelfSearch.indexedText(long)?.count, ShelfSearch.maxTextCharacters)
    }
}

final class ShelfTextIndexTests: XCTestCase {
    private func entry(_ text: String, modified: TimeInterval = 10, size: Int64 = 100, saved: Date) -> ShelfTextIndex.Entry {
        ShelfTextIndex.Entry(text: text, modified: modified, size: size, savedAt: saved)
    }

    func testAnEntryOnlyAnswersWhenDateAndSizeStillMatch() {
        let index = ["/tmp/a.png": entry("invoice", modified: 10, size: 100, saved: Date())]
        XCTAssertEqual(ShelfTextIndex.text(forPath: "/tmp/a.png", modified: 10, size: 100, in: index), "invoice")
        XCTAssertNil(ShelfTextIndex.text(forPath: "/tmp/a.png", modified: 11, size: 100, in: index))
        XCTAssertNil(ShelfTextIndex.text(forPath: "/tmp/a.png", modified: 10, size: 99, in: index))
        XCTAssertNil(ShelfTextIndex.text(forPath: "/tmp/missing.png", modified: 10, size: 100, in: index))
    }

    func testInsertingReplacesAndEvictsTheOldestReadsBeyondTheLimit() {
        var index: [String: ShelfTextIndex.Entry] = [:]
        for step in 0..<3 {
            index = ShelfTextIndex.inserting(entry("t\(step)", saved: Date(timeIntervalSinceReferenceDate: Double(step))),
                                             forPath: "/tmp/\(step).png", into: index, limit: 3)
        }
        XCTAssertEqual(index.count, 3)
        index = ShelfTextIndex.inserting(entry("new", saved: Date(timeIntervalSinceReferenceDate: 10)),
                                         forPath: "/tmp/new.png", into: index, limit: 3)
        XCTAssertEqual(index.count, 3)
        XCTAssertNil(index["/tmp/0.png"], "the oldest read goes first")
        XCTAssertNotNil(index["/tmp/new.png"])

        index = ShelfTextIndex.inserting(entry("again", saved: Date(timeIntervalSinceReferenceDate: 11)),
                                         forPath: "/tmp/1.png", into: index, limit: 3)
        XCTAssertEqual(index["/tmp/1.png"]?.text, "again")
        XCTAssertEqual(index.count, 3, "replacing does not add an entry")
    }

    func testPruningKeepsOnlyPathsStillOnTheShelf() {
        let index = [
            "/tmp/a.png": entry("a", saved: Date()),
            "/tmp/gone.png": entry("gone", saved: Date()),
        ]
        XCTAssertEqual(Array(ShelfTextIndex.pruning(index, keeping: ["/tmp/a.png"]).keys), ["/tmp/a.png"])
    }

    func testIndexRoundTripsThroughDefaultsAndMalformedValueLoadsEmpty() {
        let name = "ShelfTextIndex.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let index = ["/tmp/a.png": entry("invoice", saved: Date(timeIntervalSinceReferenceDate: 5))]
        ShelfTextIndex.save(index, defaults: defaults)
        XCTAssertEqual(ShelfTextIndex.load(defaults: defaults), index)
        defaults.set(Data("nope".utf8), forKey: ShelfTextIndex.defaultsKey)
        XCTAssertTrue(ShelfTextIndex.load(defaults: defaults).isEmpty)
    }
}
