import XCTest
@testable import KatiKati

final class DayProgressTests: XCTestCase {
    private func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    func testFractionAtKnownHoursOfAUTCDay() {
        let calendar = utcCalendar()
        XCTAssertEqual(DayProgress.make(now: date("2026-12-03T00:00:00Z"), calendar: calendar).fraction, 0, accuracy: 0.0001)
        XCTAssertEqual(DayProgress.make(now: date("2026-12-03T06:00:00Z"), calendar: calendar).fraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(DayProgress.make(now: date("2026-12-03T18:00:00Z"), calendar: calendar).fraction, 0.75, accuracy: 0.0001)
    }

    func testRemainingAndPercentUseTheSameClock() {
        let progress = DayProgress.make(now: date("2026-12-03T18:00:00Z"), calendar: utcCalendar())
        XCTAssertEqual(progress.remaining, 6 * 3600, accuracy: 0.001)
        XCTAssertEqual(progress.percent, 75)
        XCTAssertFalse(progress.isComplete)
    }

    func testEndOfDayIsCompleteAndNeverOverflows() {
        let calendar = utcCalendar()
        let end = DayProgress.make(now: date("2026-12-03T23:59:59Z"), calendar: calendar)
        XCTAssertEqual(end.percent, 99, "100% is reserved for the actual end of the day")
        let after = DayProgress.make(now: date("2026-12-04T00:00:01Z"), calendar: calendar)
        XCTAssertEqual(after.fraction, 0, accuracy: 0.0001, "a new day starts at zero")
        let past = DayProgress(start: date("2026-12-03T00:00:00Z"), end: date("2026-12-04T00:00:00Z"), now: date("2026-12-04T09:00:00Z"))
        XCTAssertEqual(past.fraction, 1)
        XCTAssertEqual(past.remaining, 0)
        XCTAssertEqual(past.percent, 100)
        XCTAssertTrue(past.isComplete)
    }

    func testDaylightSavingDayIsTwentyThreeHours() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // 2026-03-08 is the US spring-forward day in Los Angeles.
        let progress = DayProgress.make(now: date("2026-03-08T12:00:00-08:00"), calendar: calendar)
        XCTAssertEqual(progress.duration, 23 * 3600, accuracy: 1)
        XCTAssertGreaterThan(progress.fraction, 0)
        XCTAssertLessThan(progress.fraction, 1)
    }

    func testMissingDayIntervalFallsBackToTwentyFourHours() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = date("2026-12-03T06:00:00Z")
        let start = calendar.startOfDay(for: now)
        let fallback = DayProgress(start: start, end: start.addingTimeInterval(86_400), now: now)
        XCTAssertEqual(fallback.duration, 86_400, accuracy: 0.001)
        XCTAssertEqual(fallback.percent, 25)
    }
}
