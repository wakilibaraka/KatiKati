import XCTest
@testable import KatiKati

final class LiveEventMatrixTests: XCTestCase {
    func testEveryFixtureCasePassesThroughTheShippedDecisions() {
        let results = LiveEventMatrix.run()
        XCTAssertEqual(results.count, LiveEventMatrix.cases.count)
        for result in results {
            XCTAssertTrue(result.passed, "\(result.id): \(result.failures.joined(separator: "; "))")
        }
    }

    func testMatrixCoversTheEventKindsTheTreeCanProduce() {
        XCTAssertEqual(Set(LiveEventMatrix.cases.map(\.id)),
                       ["track", "timer", "focus", "countdown", "clipboard-both", "clipboard-banner", "off", "download"])
        XCTAssertTrue(LiveEventMatrix.summary().hasSuffix("8/8 cases passed"))
    }

    /// The matrix must be able to fail; otherwise a green run means nothing.
    func testAMismatchedExpectationIsReported() {
        let broken = LiveMatrixCase(
            id: "broken",
            label: "wrong surface on purpose",
            route: .notch,
            usable: [.notch, .dock],
            bannersEnabled: false,
            steps: [(0, .delivery(.timerFinished(total: 5)), .init(surfaces: [.dock]))]
        )
        let results = LiveEventMatrix.run([broken])
        XCTAssertEqual(results.count, 1)
        XCTAssertFalse(results[0].passed)
        XCTAssertTrue(results[0].failures[0].contains("surfaces"))
    }

    func testMissingCapabilitiesAreNamedRatherThanFaked() {
        let gaps = LiveEventMatrix.gaps.joined(separator: " ").lowercased()
        XCTAssertTrue(gaps.contains("volume and brightness"))
        XCTAssertTrue(gaps.contains("reply"))
        XCTAssertTrue(gaps.contains("action lifetime"))
    }

    func testBannerFallbackNeedsAnOptInAndAnEmptySurfaceSet() {
        let results = LiveEventMatrix.run([LiveEventMatrix.cases.first { $0.id == "clipboard-banner" }!])
        XCTAssertTrue(results[0].passed, results[0].failures.joined(separator: "; "))
    }
}
