import Foundation
import XCTest
import HoldsUI

/// The month grid of build M, checked against the mockup WinMonth:
/// November 2026 with Monday first runs from 26 October to 6 December,
/// in weeks 44 to 49.
final class MonthDaysTests: XCTestCase {

    /// Berlin time, a locale that starts weeks on Sunday, and the ISO rule
    /// for week 1, so the test does not depend on the machine it runs on.
    private func makeCalendar(_ start: WeekStart) -> Calendar {
        var base = Calendar(identifier: .gregorian)
        base.timeZone = TimeZone(identifier: "Europe/Berlin")!
        base.locale = Locale(identifier: "en_US")
        base.minimumDaysInFirstWeek = 4
        return start.calendar(from: base)
    }

    private func date(_ calendar: Calendar, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    func testMondayFirstNovemberRunsFromTheTwentySixthOfOctober() {
        let calendar = makeCalendar(.monday)
        let days = MonthDays.grid(of: date(calendar, 11, 15), calendar: calendar)
        XCTAssertEqual(days.count, 42)
        // Across the end of summer time on 25 October: still midnight.
        XCTAssertEqual(days.first, date(calendar, 10, 26))
        XCTAssertEqual(days.last, date(calendar, 12, 6))
        XCTAssertEqual(MonthDays.symbols(["S", "M", "T", "W", "T", "F", "S"], calendar: calendar).first, "M")
    }

    func testSundayFirstStartsOnTheFirst() {
        // 1 November 2026 is a Sunday.
        let calendar = makeCalendar(.sunday)
        let days = MonthDays.grid(of: date(calendar, 11, 15), calendar: calendar)
        XCTAssertEqual(days.first, date(calendar, 11, 1))
        XCTAssertEqual(days.last, date(calendar, 12, 12))
    }

    func testWeekNumbersMatchTheMockup() {
        let calendar = makeCalendar(.monday)
        XCTAssertEqual(MonthDays.weekNumber(of: date(calendar, 10, 26), calendar: calendar), 44)
        XCTAssertEqual(MonthDays.weekNumber(of: date(calendar, 11, 16), calendar: calendar), 47)
        XCTAssertEqual(MonthDays.weekNumber(of: date(calendar, 11, 30), calendar: calendar), 49)
    }
}
