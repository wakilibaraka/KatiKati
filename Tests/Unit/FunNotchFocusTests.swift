import XCTest
@testable import KatiKati

final class FunNotchFocusTests: XCTestCase {
    // MARK: - Dial

    func testCountdownStartsAtItsTotalAndCountsDownWhileRunning() {
        var session = FunNotchDialSession()
        session.setMinutes(25)
        XCTAssertEqual(session.total, 1_500)
        XCTAssertEqual(session.remaining, 1_500)
        XCTAssertEqual(session.label(at: Date()), "25:00")

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        session.start(at: start)
        XCTAssertTrue(session.isRunning)
        XCTAssertEqual(session.remainingSeconds(at: start.addingTimeInterval(60)), 1_440)
        XCTAssertEqual(session.label(at: start.addingTimeInterval(60)), "24:00")

        session.pause(at: start.addingTimeInterval(60))
        XCTAssertFalse(session.isRunning)
        XCTAssertEqual(session.remaining, 1_440)
        // A paused countdown does not keep draining.
        XCTAssertEqual(session.remainingSeconds(at: start.addingTimeInterval(600)), 1_440)
    }

    func testCountdownCannotGoNegative() {
        var session = FunNotchDialSession()
        session.setMinutes(5)
        let start = Date()
        let end = start.addingTimeInterval(10_000)
        session.start(at: start)
        XCTAssertEqual(session.remainingSeconds(at: end), 0)
        session.pause(at: end)
        XCTAssertTrue(session.isFinished)
        XCTAssertEqual(session.progress, 1, accuracy: 0.0001)
    }

    func testStopwatchLapsRecordSplitsAndCumulative() {
        var session = FunNotchDialSession()
        session.mode = .stopwatch
        session.reset()
        let start = Date()
        session.start(at: start)
        session.lap(at: start.addingTimeInterval(5))
        session.lap(at: start.addingTimeInterval(12))
        XCTAssertEqual(session.laps.count, 2)
        XCTAssertEqual(session.laps[0].cumulative, 5, accuracy: 0.001)
        XCTAssertEqual(session.laps[1].split, 7, accuracy: 0.001)
        XCTAssertEqual(session.laps[1].cumulative, 12, accuracy: 0.001)

        session.reset()
        XCTAssertTrue(session.laps.isEmpty)
        XCTAssertFalse(session.isRunning)
    }

    func testDialTurnMapsToWholeMinutes() {
        let range = FunNotchDialSession.minimumMinutes...FunNotchDialSession.maximumMinutes
        XCTAssertEqual(FunNotchDialMath.minutes(forTurn: 0, range: range), 5)
        XCTAssertEqual(FunNotchDialMath.minutes(forTurn: 1, range: range), 60)
        XCTAssertEqual(FunNotchDialMath.minutes(forTurn: 0.5, range: range), 33)
        // Out-of-range turns clamp instead of wrapping.
        XCTAssertEqual(FunNotchDialMath.minutes(forTurn: -1, range: range), 5)
        XCTAssertEqual(FunNotchDialMath.minutes(forTurn: 2, range: range), 60)
    }

    func testPomodoroSnappingIsReusedNotReimplemented() {
        var session = FunNotchDialSession()
        session.setMinutes(7)
        XCTAssertEqual(session.total, PomodoroScrubberMath.snap(7) * 60)
    }

    // MARK: - Focus plan and log

    func testLongBreakReplacesTheShortOneEveryCycle() {
        let plan = FunNotchFocusPlan()
        XCTAssertEqual(plan.next(after: .focus, completedInCycle: 0), .shortBreak)
        XCTAssertEqual(plan.next(after: .focus, completedInCycle: 3), .longBreak)
        XCTAssertEqual(plan.next(after: .shortBreak, completedInCycle: 1), .focus)
        XCTAssertEqual(plan.skipped(from: .longBreak, completedInCycle: 3), .focus)
        XCTAssertEqual(plan.duration(for: .focus), 1_500)
        XCTAssertEqual(plan.duration(for: .shortBreak), 300)
        XCTAssertEqual(plan.duration(for: .longBreak), 900)
    }

    func testWeekAndStreakCountFromPerDayTotals() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        var log: [String: Int] = [:]
        for offset in 0..<3 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            log[FunNotchFocusLog.dayKey(day, calendar: calendar)] = 1_500
        }
        XCTAssertEqual(FunNotchFocusLog.streak(log, asOf: now, calendar: calendar), 3)

        let week = FunNotchFocusLog.week(log, asOf: now, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last, 1_500)
        XCTAssertEqual(week.first, 0)

        // A gap breaks the streak.
        guard let gap = calendar.date(byAdding: .day, value: -1, to: now) else { return XCTFail("no date") }
        log[FunNotchFocusLog.dayKey(gap, calendar: calendar)] = 0
        XCTAssertEqual(FunNotchFocusLog.streak(log, asOf: now, calendar: calendar), 1)
    }

    func testStreakSurvivesABlankToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var log: [String: Int] = [:]
        for offset in 1...2 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            log[FunNotchFocusLog.dayKey(day, calendar: calendar)] = 600
        }
        XCTAssertEqual(FunNotchFocusLog.streak(log, asOf: now, calendar: calendar), 2)
    }

    // MARK: - Site blocklist

    func testHostParsingStripsSchemePathPortAndWWW() {
        XCTAssertEqual(FunNotchSiteBlocklist.host(of: "https://www.YouTube.com/watch?v=1"), "youtube.com")
        XCTAssertEqual(FunNotchSiteBlocklist.host(of: "example.com:8080/path"), "example.com")
        XCTAssertEqual(FunNotchSiteBlocklist.host(of: "http://user:pw@news.example.com./a"), "news.example.com")
        XCTAssertNil(FunNotchSiteBlocklist.host(of: "://"))
        XCTAssertNil(FunNotchSiteBlocklist.host(of: "  "))
    }

    func testSubdomainsAreBlockedButLookalikesAreNot() {
        let list = FunNotchSiteBlocklist.normalize("youtube.com, x.com\ninstagram.com")
        XCTAssertEqual(list, ["youtube.com", "x.com", "instagram.com"])
        XCTAssertTrue(FunNotchSiteBlocklist.isBlocked(host: "youtube.com", by: list))
        XCTAssertTrue(FunNotchSiteBlocklist.isBlocked(host: "music.youtube.com", by: list))
        XCTAssertFalse(FunNotchSiteBlocklist.isBlocked(host: "notyoutube.com", by: list))
        XCTAssertFalse(FunNotchSiteBlocklist.isBlocked(host: "youtube.com.evil.test", by: list))
        XCTAssertEqual(FunNotchSiteBlocklist.blockedHost(in: "https://m.x.com/a", blocklist: list), "m.x.com")
        XCTAssertNil(FunNotchSiteBlocklist.blockedHost(in: "https://example.com", blocklist: list))
    }

    @MainActor
    func testRedirectScriptCarriesHostsAndTheLocalPage() {
        let script = FunNotchFocusBlocker.redirectScript(
            app: "Safari",
            hosts: ["youtube.com", "x.com"],
            target: "file:///tmp/blocked.html"
        )
        XCTAssertTrue(script.contains("tell application \"Safari\""))
        XCTAssertTrue(script.contains("\"youtube.com\""))
        XCTAssertTrue(script.contains("file:///tmp/blocked.html"))
    }

    // MARK: - Screenshot catch

    @MainActor
    func testOnlyRealCaptureNamesCount() {
        XCTAssertTrue(FunNotchScreenshotCatcher.isScreenshotName("Screenshot 2026-12-02 at 10.14.02.png"))
        XCTAssertTrue(FunNotchScreenshotCatcher.isScreenshotName("Screen Shot 2026-12-02 at 10.14.02.png"))
        XCTAssertFalse(FunNotchScreenshotCatcher.isScreenshotName("Screenshot notes.txt"))
        XCTAssertFalse(FunNotchScreenshotCatcher.isScreenshotName("holiday.png"))
    }
}
