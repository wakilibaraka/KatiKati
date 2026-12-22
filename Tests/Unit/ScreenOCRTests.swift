import CoreGraphics
import XCTest
@testable import KatiKati

final class ScreenOCRTextTests: XCTestCase {
    private func block(_ text: String, x: CGFloat, y: CGFloat, height: CGFloat = 0.08) -> CaptureRules.Block {
        CaptureRules.Block(text: text, box: CGRect(x: x, y: y, width: 0.4, height: height))
    }

    func testMultiLineOrderingAndSameLineJoin() {
        let blocks = [
            block("world", x: 0.45, y: 0.40),
            block("Hello", x: 0.05, y: 0.41),
            block("Second line", x: 0.05, y: 0.20),
            block("Third line", x: 0.05, y: 0.02)
        ]
        XCTAssertEqual(ScreenOCRText.joined(blocks), "Hello world\nSecond line\nThird line")
    }

    func testWhitespaceCleanupDropsBlankLines() {
        XCTAssertEqual(
            ScreenOCRText.normalized("  Hello\t\tworld  \n\n  second    line \n \t\n"),
            "Hello world\nsecond line"
        )
        XCTAssertEqual(ScreenOCRText.normalized(" \n\t "), "")
    }

    func testEmptyImageOrNoTextIsNoText() {
        XCTAssertEqual(ScreenOCRText.joined([]), "")
        XCTAssertEqual(ScreenOCRText.outcome(cancelled: false, recognized: nil), .noText)
        XCTAssertEqual(ScreenOCRText.outcome(cancelled: false, recognized: " \n\t "), .noText)
    }

    func testCancellationWinsOverRecognizedText() {
        XCTAssertEqual(ScreenOCRText.outcome(cancelled: true, recognized: "Hello"), .cancelled)
        XCTAssertEqual(ScreenOCRText.outcome(cancelled: false, recognized: "  Hello \n world "), .text("Hello\nworld"))
    }
}
