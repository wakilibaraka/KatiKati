import CoreGraphics
import XCTest
@testable import KatiKati

final class NotchRestClaimBuilderTests: XCTestCase {
    private let gigabyte: UInt64 = 1_073_741_824
    private let anchored = [
        NotchRestAnchors.storageClaim(freeBytes: 142 * 1_073_741_824),
        NotchRestAnchors.batteryClaim(BatteryStatus(level: 84, isCharging: false, isPluggedIn: false))!,
    ]
    private let wideGeometry = NotchWingGeometry.notchless(capsuleWidth: 420)
    private let notchedGeometry = NotchWingGeometry.notched(earWidth: 64, cameraKeepoutWidth: 183)

    private func plan(_ facts: NotchRestActivityFacts, geometry: NotchWingGeometry? = nil) -> NotchRestPlan {
        let claims = anchored + NotchRestClaimBuilder.claims(from: facts)
        return NotchRestArbitrator.resolve(claims: claims, geometry: geometry ?? wideGeometry)
    }

    func testZoomWithBatteryWingAndBatteryStillOnRight() {
        var facts = NotchRestActivityFacts()
        facts.callPlatform = .zoom
        let result = plan(facts)
        XCTAssertEqual(result.left.slot, .call)
        XCTAssertEqual(result.left.presentation?.symbol, "video.fill")
        XCTAssertEqual(result.left.destination, .notchPage(.teleprompter))
        XCTAssertEqual(result.right.slot, .battery, "Zoom claims one wing only")
        XCTAssertTrue(result.right.isDefaultAnchor)
        XCTAssertTrue(result.satisfiesOneWingCap)
    }

    func testAIWithBatteryWing() {
        var facts = NotchRestActivityFacts()
        facts.aiActiveName = "Claude"
        facts.aiSymbol = "asterisk"
        let result = plan(facts)
        XCTAssertEqual(result.left.slot, .ai)
        XCTAssertEqual(result.left.destination, .notchPage(.aiTracker))
        XCTAssertEqual(result.right.slot, .battery)
        XCTAssertTrue(result.satisfiesOneWingCap)
    }

    func testZoomAndAICoexistOneWingEach() {
        var facts = NotchRestActivityFacts()
        facts.callPlatform = .zoom
        facts.aiActiveName = "Codex"
        let result = plan(facts)
        XCTAssertEqual(result.left.slot, .call)
        XCTAssertEqual(result.right.slot, .ai)
        XCTAssertFalse(result.left.isDefaultAnchor)
        XCTAssertFalse(result.right.isDefaultAnchor)
        XCTAssertTrue(result.satisfiesOneWingCap)
    }

    func testMusicAndDownloadsCoexist() {
        var facts = NotchRestActivityFacts()
        facts.musicTitle = "Midnight City"
        facts.musicArtist = "M83"
        facts.downloadName = "macOS-SDK.xip"
        facts.downloadProgress = 0.68
        let result = plan(facts)
        XCTAssertEqual(result.left.slot, .music)
        XCTAssertEqual(result.right.slot, .downloads)
        XCTAssertEqual(result.destination(for: .left), .notchPage(.audioDeck))
        XCTAssertEqual(result.destination(for: .right), .sideDeck(.downloads))
        XCTAssertTrue(result.satisfiesOneWingCap)
    }

    func testThirdActivityOverflowsToBadgeNotATakeover() {
        var facts = NotchRestActivityFacts()
        facts.callPlatform = .zoom
        facts.aiActiveName = "Claude"
        facts.musicTitle = "Song"
        let result = plan(facts)
        XCTAssertEqual(result.left.slot, .call)
        XCTAssertEqual(result.right.slot, .ai)
        XCTAssertEqual(result.overflowCount, 1)
        XCTAssertEqual(result.right.shownOverflowBadge, 1)
    }

    func testSmartHomeAndTimerResolveIntoSingleWings() {
        var facts = NotchRestActivityFacts()
        facts.smartHomeOnCount = 2
        facts.smartHomeSummary = "22°"
        facts.smartHomeUsesWind = true
        let home = plan(facts)
        XCTAssertEqual(home.left.slot, .smartHome)
        XCTAssertEqual(home.left.presentation?.symbol, "wind")
        XCTAssertEqual(home.right.slot, .battery)
        XCTAssertEqual(home.left.destination, .notchPage(.smartHome))

        var timerFacts = NotchRestActivityFacts()
        timerFacts.timerRemainingSeconds = 125
        let timer = plan(timerFacts)
        XCTAssertEqual(timer.left.slot, .timer)
        XCTAssertEqual(timer.left.presentation?.text, "2:05")
        XCTAssertEqual(timer.right.slot, .battery)

        timerFacts.focusRemainingSeconds = 1500
        XCTAssertEqual(plan(timerFacts).left.presentation?.text, "25:00", "focus replaces timer in the single timer slot")
    }

    func testPendingApprovalClaimsAIAndNoMusicWhenIdle() {
        var facts = NotchRestActivityFacts()
        facts.approvalPending = true
        let approval = plan(facts)
        XCTAssertEqual(approval.left.slot, .ai)
        XCTAssertEqual(approval.left.presentation?.text, "AI")
        let idle = plan(NotchRestActivityFacts())
        XCTAssertEqual(idle.left.slot, .storage)
        XCTAssertEqual(idle.right.slot, .battery)
        XCTAssertEqual(idle.overflowCount, 0)
    }

    func testNarrowNotchedWingsStayInsideBudgetWithActivities() {
        var facts = NotchRestActivityFacts()
        facts.callPlatform = .zoom
        facts.musicTitle = "A very long song title for a narrow notch"
        let result = plan(facts, geometry: notchedGeometry)
        XCTAssertEqual(result.left.slot, .call)
        XCTAssertEqual(result.right.slot, .music)
        XCTAssertLessThanOrEqual(result.left.usedWidth, notchedGeometry.wingBudget)
        XCTAssertLessThanOrEqual(result.right.usedWidth, notchedGeometry.wingBudget)
        XCTAssertNotNil(result.left.presentation)
        XCTAssertNotNil(result.right.presentation)
        XCTAssertTrue(result.satisfiesOneWingCap)
    }

    func testNarrowWingKeepsLabelsForLongMusicAndUnknownDownload() {
        var facts = NotchRestActivityFacts()
        facts.musicTitle = "Kirk Franklin - Love Theory (cover) [Q8BOSBu1eLI]"
        facts.downloadName = "NR6-Release-Build-2026.zip"
        let result = plan(facts, geometry: notchedGeometry)
        XCTAssertEqual(result.left.slot, .music)
        XCTAssertEqual(result.right.slot, .downloads)
        XCTAssertEqual(result.left.presentation?.text, "Kirk")
        XCTAssertEqual(result.right.presentation?.text, "NR6")
        XCTAssertLessThanOrEqual(result.left.usedWidth, notchedGeometry.wingBudget)
        XCTAssertLessThanOrEqual(result.right.usedWidth, notchedGeometry.wingBudget)
    }

    func testNarrowWingKeepsLabelsForCallAndAIProviders() {
        for platform in MeetingCallPlatform.allCases {
            var facts = NotchRestActivityFacts()
            facts.callPlatform = platform
            let result = plan(facts, geometry: notchedGeometry)
            XCTAssertNotNil(result.left.presentation?.text, "missing call label for \(platform)")
            XCTAssertLessThanOrEqual(result.left.usedWidth, notchedGeometry.wingBudget)
        }
        for name in ["Claude", "Codex", "OpenCode", "GitHub Copilot"] {
            var facts = NotchRestActivityFacts()
            facts.aiActiveName = name
            let result = plan(facts, geometry: notchedGeometry)
            XCTAssertNotNil(result.left.presentation?.text, "missing AI label for \(name)")
            XCTAssertLessThanOrEqual(result.left.usedWidth, notchedGeometry.wingBudget)
        }
    }

    func testTimerTextFormatting() {
        XCTAssertEqual(NotchRestClaimBuilder.timerText(seconds: 0), "0:00")
        XCTAssertEqual(NotchRestClaimBuilder.timerText(seconds: 59), "0:59")
        XCTAssertEqual(NotchRestClaimBuilder.timerText(seconds: 3601), "60:01")
        XCTAssertEqual(NotchRestClaimBuilder.timerText(seconds: -5), "0:00")
    }
}
