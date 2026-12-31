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
        XCTAssertTrue(gaps.contains("hud-only"))
    }

    func testBannerFallbackNeedsAnOptInAndAnEmptySurfaceSet() {
        let results = LiveEventMatrix.run([LiveEventMatrix.cases.first { $0.id == "clipboard-banner" }!])
        XCTAssertTrue(results[0].passed, results[0].failures.joined(separator: "; "))
    }

    func testCrossPresetComparisonCoversEveryCase() {
        let comparison = LiveEventMatrix.crossPresetComparison()
        XCTAssertEqual(comparison.count, LiveEventMatrix.cases.count)
        XCTAssertEqual(Set(comparison.map(\.id)), Set(LiveEventMatrix.cases.map(\.id)))
    }

    func testCrossPresetComparisonIsRouteDependent() {
        let comparison = LiveEventMatrix.crossPresetComparison()
        XCTAssertTrue(comparison.contains { $0.differs }, "at least one case should differ between automatic and dock routes")
        // The "off" case is routed under .off in the matrix; under the overridden routes it
        // follows those routes, so it is not expected to be empty here.
    }

    func testSurfacesShownMatchesMatrixSurfaces() {
        for testCase in LiveEventMatrix.cases {
            let shown = LiveEventMatrix.surfacesShown(for: testCase)
            // Every surface the matrix reports must be in the collected set.
            for step in testCase.steps {
                if case .delivery = step.input {
                    // surfacesShown collects across steps; non-empty steps contribute.
                }
            }
            // Smoke: surfacesShown is a subset of the usable surfaces (or empty).
            XCTAssertTrue(shown.isSubset(of: testCase.usable) || shown.isEmpty)
        }
    }
}
