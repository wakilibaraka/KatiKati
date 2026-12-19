import CoreGraphics
import XCTest
@testable import KatiKati

final class RestingToastLayoutTests: XCTestCase {
    private let german = ("Neue Nachricht von einer sehr langen Absenderbezeichnung im Posteingang",
                         "Der gesamte Nachrichtentext ist deutlich länger als eine einzelne Zeile und muss umbrochen werden.")
    private let russian = ("Новое уведомление от отправителя с очень длинным названием организации",
                           "Полный текст сообщения заметно длиннее одной строки и должен переноситься без обрезания.")
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testWidthClampsToSafeAreaOnNotchedAndExternalDisplays() {
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 3440), 420, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 1440), 420, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 320), 288, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 200), 168, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 0), 0, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: .nan), 0, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: -100), 0, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 1440, preferred: 2000), 420, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 1440, preferred: 10), RestingToastLayout.minimumWidth, accuracy: 0.01)
        XCTAssertEqual(RestingToastLayout.clampedWidth(screenWidth: 180, preferred: 10), RestingToastLayout.minimumWidth, accuracy: 0.01)
    }

    func testLongGermanAndRussianToastsWrapWithinThreeLines() {
        for (headline, detail) in [german, russian] {
            let layout = RestingToastLayout.layout(title: headline, detail: detail, screenWidth: 1440)
            XCTAssertLessThanOrEqual(layout.width, RestingToastLayout.maxWidth)
            XCTAssertLessThanOrEqual(layout.totalLines, RestingToastLayout.maxLines)
            XCTAssertGreaterThan(layout.titleLines, 0)
            XCTAssertGreaterThan(layout.detailLines, 0)
            XCTAssertEqual(layout.detailLines, RestingToastLayout.maxLines - layout.titleLines)
            XCTAssertTrue(layout.isTruncated, "overflow beyond 3 lines must end in a tail ellipsis")
            XCTAssertGreaterThan(layout.textWidth, 0)
            XCTAssertLessThanOrEqual(layout.textWidth, layout.width)
            XCTAssertGreaterThan(layout.estimatedHeight, 0)
        }
        let narrow = RestingToastLayout.layout(title: german.0, detail: german.1, screenWidth: 320)
        XCTAssertEqual(narrow.width, 288, accuracy: 0.01)
        XCTAssertLessThanOrEqual(narrow.totalLines, 3)
        XCTAssertTrue(narrow.isTruncated)
    }

    func testShortToastIsNotTruncatedAndActionShrinksTextWidth() {
        let short = RestingToastLayout.layout(title: "Kopiert", detail: "Hallo", screenWidth: 1440)
        XCTAssertFalse(short.isTruncated)
        XCTAssertEqual(short.titleLines, 1); XCTAssertEqual(short.detailLines, 1)
        XCTAssertLessThan(short.width, RestingToastLayout.maxWidth)
        let plain = RestingToastLayout.layout(title: "Kopiert", detail: "Hallo", screenWidth: 1440, preferredWidth: 300)
        let withAction = RestingToastLayout.layout(title: "Kopiert", detail: "Hallo", screenWidth: 1440, hasAction: true, preferredWidth: 300)
        XCTAssertEqual(plain.width, 300, accuracy: 0.01); XCTAssertEqual(withAction.width, 300, accuracy: 0.01)
        XCTAssertLessThan(withAction.textWidth, plain.textWidth, "the action button reserves its own width")
        let tiny = RestingToastLayout.layout(title: "A", detail: "B", screenWidth: 0)
        XCTAssertEqual(tiny.width, 0); XCTAssertEqual(tiny.totalLines, 0)
    }

    func testUnbrokenTokenSplitsAndTruncatesAfterThreeLines() {
        let token = String(repeating: "x", count: 400)
        let result = RestingToastLayout.wrap(text: token, width: 200, fontSize: 13, maxLines: 3)
        XCTAssertEqual(result.lines, 3); XCTAssertTrue(result.truncated)
        XCTAssertEqual(RestingToastLayout.wrap(text: "   ", width: 200, fontSize: 13).lines, 0)
        XCTAssertEqual(RestingToastLayout.wrap(text: "Hallo Welt", width: 200, fontSize: 13).lines, 1)
        XCTAssertFalse(RestingToastLayout.wrap(text: "Hallo Welt", width: 200, fontSize: 13).truncated)
    }

    func testAnchorOriginSitsBelowNotchAndClampsToScreen() {
        let notch = CGRect(x: 565, y: 868, width: 310, height: 32)
        let origin = RestingToastLayout.anchorOrigin(toastSize: CGSize(width: 300, height: 60), notchFrame: notch, screenFrame: screen)
        XCTAssertEqual(origin.x, 720 - 150, accuracy: 0.01)
        XCTAssertEqual(origin.y, 868 - RestingToastLayout.anchorGap - 60, accuracy: 0.01)
        let edgeNotch = CGRect(x: 10, y: 868, width: 100, height: 32)
        let clamped = RestingToastLayout.anchorOrigin(toastSize: CGSize(width: 300, height: 60), notchFrame: edgeNotch, screenFrame: screen)
        XCTAssertGreaterThanOrEqual(clamped.x, RestingToastLayout.screenMargin)
        XCTAssertLessThanOrEqual(clamped.x + 300, 1440 - RestingToastLayout.screenMargin)
    }

    func testHoverPauseFreezesRemainingTimeAndResumesOnlyOnce() {
        var timer = RestingToastTimer(duration: 2.6)
        timer.start(now: 100)
        XCTAssertTrue(timer.isRunning); XCTAssertEqual(timer.deadline ?? 0, 102.6, accuracy: 0.001)
        XCTAssertFalse(timer.hasExpired(now: 102.59))
        XCTAssertTrue(timer.hasExpired(now: 102.6), "expires exactly once at the deadline")
        XCTAssertFalse(timer.hasExpired(now: 102.7)); XCTAssertFalse(timer.isRunning)
        timer.start(now: 200)
        XCTAssertTrue(timer.pause(now: 201)); XCTAssertTrue(timer.isPaused)
        XCTAssertFalse(timer.isRunning, "paused timer clears the deadline so dismiss work cancels")
        XCTAssertEqual(timer.remaining, 1.6, accuracy: 0.001)
        XCTAssertFalse(timer.hasExpired(now: 500), "hovered toast never expires")
        XCTAssertFalse(timer.pause(now: 202), "a second pause is a no-op")
        XCTAssertTrue(timer.resume(now: 210)); XCTAssertFalse(timer.isPaused)
        XCTAssertEqual(timer.deadline ?? 0, 211.6, accuracy: 0.001)
        XCTAssertFalse(timer.hasExpired(now: 211.59)); XCTAssertTrue(timer.hasExpired(now: 211.6))
        XCTAssertFalse(timer.resume(now: 212), "resume without a pause is a no-op")
        timer.start(now: 300); XCTAssertTrue(timer.pause(now: 300.5))
        XCTAssertEqual(timer.remaining, 2.1, accuracy: 0.001)
    }

    func testZeroDurationTimerExpiresImmediatelyAndStopClearsState() {
        var timer = RestingToastTimer(duration: 0)
        timer.start(now: 10); XCTAssertTrue(timer.hasExpired(now: 10))
        timer.start(now: 20); timer.stop()
        XCTAssertFalse(timer.isRunning); XCTAssertFalse(timer.isPaused)
        XCTAssertFalse(timer.hasExpired(now: 30))
    }
}
