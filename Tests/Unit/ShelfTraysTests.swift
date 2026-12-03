import XCTest
@testable import KatiKati

final class ShelfTraysTests: XCTestCase {
    private func item(_ path: String, pinned: Bool = false, age: TimeInterval = 0) -> ShelfItem {
        ShelfItem(path: path, isPinned: pinned, addedAt: Date(timeIntervalSince1970: 1_000 - age))
    }

    func testExtensionsMapToTraysCaseInsensitively() {
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/Shot.PNG"), .images)
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/report.pdf"), .documents)
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/bundle.zip"), .archives)
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/clip.MOV"), .media)
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/README"), .other)
        XCTAssertEqual(ShelfTrayKind.kind(forPath: "/tmp/thing.weird"), .other)
    }

    func testGroupingUsesTrayOrderAndSkipsEmptyTrays() {
        let trays = ShelfTrays.group([
            item("/tmp/note.txt"),
            item("/tmp/photo.heic"),
            item("/tmp/archive.tar.gz"),
        ])
        XCTAssertEqual(trays.map(\.kind), [.images, .documents, .archives])
        XCTAssertEqual(trays.map { $0.items.count }, [1, 1, 1])
    }

    func testIncomingOrderInsideATrayIsPreserved() {
        let pinnedOld = item("/tmp/a.png", pinned: true, age: 500)
        let newImage = item("/tmp/b.png", age: 0)
        let doc = item("/tmp/c.pdf", age: 10)
        let trays = ShelfTrays.group([pinnedOld, newImage, doc])
        XCTAssertEqual(trays[0].items.map(\.path), ["/tmp/a.png", "/tmp/b.png"], "pin stays first inside its tray")
        XCTAssertEqual(trays[1].items.map(\.path), ["/tmp/c.pdf"])
    }

    func testEmptyInputHasNoTrays() {
        XCTAssertTrue(ShelfTrays.group([]).isEmpty)
    }

    func testDuplicatePathsStayInTheirTrayInOrder() {
        let trays = ShelfTrays.group([item("/tmp/x.zip"), item("/tmp/x.zip")])
        XCTAssertEqual(trays.count, 1)
        XCTAssertEqual(trays[0].items.count, 2)
    }

    func testEveryKindHasASymbol() {
        for kind in ShelfTrayKind.allCases {
            XCTAssertFalse(kind.symbol.isEmpty, "\(kind)")
        }
    }
}
