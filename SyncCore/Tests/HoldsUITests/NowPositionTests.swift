import XCTest
@testable import HoldsUI

/// Build 1.0.1: the "now" line belongs to today's column only, checked again
/// each minute, so at midnight it moves to the next day instead of running on.
final class NowPositionTests: XCTestCase {
    private var berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current
        return calendar
    }()

    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = berlin.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text) ?? .distantPast
    }

    func testEveningOnItsOwnDay() throws {
        let hours = try XCTUnwrap(NowPosition.hours(in: at("2026-12-02 00:00"), now: at("2026-12-02 22:30"), calendar: berlin))
        XCTAssertEqual(hours, 22.5, accuracy: 0.001)
    }

    func testOneMinuteBeforeMidnight() throws {
        let hours = try XCTUnwrap(NowPosition.hours(in: at("2026-12-02 00:00"), now: at("2026-12-02 23:59"), calendar: berlin))
        XCTAssertLessThan(hours, 24)
    }

    func testAtMidnightYesterdayLosesTheLine() {
        XCTAssertNil(NowPosition.hours(in: at("2026-12-02 00:00"), now: at("2026-12-03 00:00"), calendar: berlin))
        XCTAssertNil(NowPosition.hours(in: at("2026-12-02 00:00"), now: at("2026-12-03 00:41"), calendar: berlin))
    }

    func testAtMidnightTheNextDayTakesItAtTheTop() throws {
        let hours = try XCTUnwrap(NowPosition.hours(in: at("2026-12-03 00:00"), now: at("2026-12-03 00:00"), calendar: berlin))
        XCTAssertEqual(hours, 0, accuracy: 0.001)
    }

    func testADayAheadShowsNothing() {
        XCTAssertNil(NowPosition.hours(in: at("2026-12-04 00:00"), now: at("2026-12-03 10:00"), calendar: berlin))
    }

    func testClockChangeDayCountsRealHours() throws {
        // 2027-03-28, Berlin goes from 02:00 to 03:00: at 04:00 three hours have passed.
        let hours = try XCTUnwrap(NowPosition.hours(in: at("2027-03-28 00:00"), now: at("2027-03-28 04:00"), calendar: berlin))
        XCTAssertEqual(hours, 3, accuracy: 0.001)
    }
}
