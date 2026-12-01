import XCTest
@testable import HoldsUI

/// Mockup S10hRepeatTitle: how often a repeating event repeats, in words.
final class RepeatTextTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    /// Wednesday, 2 December 2026, 18:00 in Berlin.
    private var wednesday: Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 18))!
    }

    func testPhrasesForEveryUnitAndInterval() {
        XCTAssertEqual(RepeatPattern(unit: .day, interval: 1)?.phrase, "daily")
        XCTAssertEqual(RepeatPattern(unit: .week, interval: 1)?.phrase, "weekly")
        XCTAssertEqual(RepeatPattern(unit: .month, interval: 1)?.phrase, "monthly")
        XCTAssertEqual(RepeatPattern(unit: .year, interval: 1)?.phrase, "yearly")
        XCTAssertEqual(RepeatPattern(unit: .week, interval: 2)?.phrase, "every 2 weeks")
        XCTAssertEqual(RepeatPattern(unit: .month, interval: 3)?.phrase, "every 3 months")
        XCTAssertNil(RepeatPattern(unit: .day, interval: 0))
    }

    func testTitleFallsBackToRepeats() {
        XCTAssertEqual(RepeatText.title("Standup", RepeatPattern(unit: .day, interval: 1)), "Standup repeats daily")
        XCTAssertEqual(RepeatText.title("Standup", nil), "Standup repeats")
    }

    func testRuleThatNamesTheFirstDateIsPlain() {
        let weekly = RepeatPattern.Shape(unit: .week, interval: 1, weekdays: [4])
        XCTAssertEqual(RepeatPattern.plain(weekly, start: wednesday, calendar: berlin)?.phrase, "weekly")
        let monthly = RepeatPattern.Shape(unit: .month, interval: 1, monthDays: [2])
        XCTAssertEqual(RepeatPattern.plain(monthly, start: wednesday, calendar: berlin)?.phrase, "monthly")
        let yearly = RepeatPattern.Shape(unit: .year, interval: 1, monthDays: [2], months: [12])
        XCTAssertEqual(RepeatPattern.plain(yearly, start: wednesday, calendar: berlin)?.phrase, "yearly")
        let fortnight = RepeatPattern.Shape(unit: .week, interval: 2, weekdays: [4])
        XCTAssertEqual(RepeatPattern.plain(fortnight, start: wednesday, calendar: berlin)?.phrase, "every 2 weeks")
    }

    func testRicherRulesStayPlainRepeats() {
        let weekdays = RepeatPattern.Shape(unit: .week, interval: 1, weekdays: [2, 3, 4, 5, 6])
        XCTAssertNil(RepeatPattern.plain(weekdays, start: wednesday, calendar: berlin))
        let dailyOnWeekdays = RepeatPattern.Shape(unit: .day, interval: 1, weekdays: [4])
        XCTAssertNil(RepeatPattern.plain(dailyOnWeekdays, start: wednesday, calendar: berlin))
        let secondTuesday = RepeatPattern.Shape(unit: .month, interval: 1, weekdays: [3], hasNumberedWeekday: true)
        XCTAssertNil(RepeatPattern.plain(secondTuesday, start: wednesday, calendar: berlin))
        let lastDay = RepeatPattern.Shape(unit: .month, interval: 1, monthDays: [-1])
        XCTAssertNil(RepeatPattern.plain(lastDay, start: wednesday, calendar: berlin))
        let otherWeekday = RepeatPattern.Shape(unit: .week, interval: 1, weekdays: [2])
        XCTAssertNil(RepeatPattern.plain(otherWeekday, start: wednesday, calendar: berlin))
        let setPosition = RepeatPattern.Shape(unit: .month, interval: 1, hasOtherFilters: true)
        XCTAssertNil(RepeatPattern.plain(setPosition, start: wednesday, calendar: berlin))
    }

    func testDateLinesNameTheDay() {
        let day = DayText.short(wednesday)
        XCTAssertEqual(RepeatText.thisOne(wednesday), "This one is \(day).")
        XCTAssertEqual(RepeatText.change(on: wednesday, newStart: nil, isEdit: false),
                       "Delete only on \(day), or this one and every later one?")
        XCTAssertEqual(RepeatText.change(on: wednesday, newStart: wednesday, isEdit: true),
                       "Change only on \(day), or this one and every later one?")
        XCTAssertTrue(RepeatText.change(on: wednesday, newStart: wednesday, isEdit: false)
            .hasPrefix("Move to \(ClockText.time(wednesday)) only on \(day)"))
    }
}
