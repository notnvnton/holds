import XCTest
@testable import HoldsUI

/// Build 6M: time follows the 12- or 24-hour clock, two-digit hours stay.
final class ClockTextTests: XCTestCase {
    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    private let us = Locale(identifier: "en_US")
    private let de = Locale(identifier: "de_DE")

    private func at(_ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = berlin
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: hour, minute: minute))!
    }

    /// Newer systems put a narrow space before AM and PM.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testTwelveHourRangeSharesItsPM() {
        XCTAssertEqual(plain(ClockText.range(at(14, 30), at(16, 30), locale: us, timeZone: berlin)), "02:30 to 04:30 PM")
        XCTAssertEqual(plain(ClockText.time(at(17, 30), locale: us, timeZone: berlin)), "05:30 PM")
    }

    func testTwelveHourRangeAcrossNoonKeepsBoth() {
        XCTAssertEqual(plain(ClockText.range(at(11, 0), at(13, 0), locale: us, timeZone: berlin)), "11:00 AM to 01:00 PM")
    }

    func testTwentyFourHourStaysAsItWas() {
        XCTAssertEqual(ClockText.range(at(14, 30), at(16, 30), locale: de, timeZone: berlin), "14:30 to 16:30")
        XCTAssertEqual(ClockText.time(at(9, 0), locale: de, timeZone: berlin), "09:00")
    }

    func testHourLabels() {
        XCTAssertEqual(plain(ClockText.hour(13, locale: us, timeZone: berlin)), "1 PM")
        XCTAssertEqual(plain(ClockText.hour(0, locale: us, timeZone: berlin)), "12 AM")
        XCTAssertEqual(ClockText.hour(13, locale: de, timeZone: berlin), "13:00")
        XCTAssertEqual(ClockText.hour(7, locale: de, timeZone: berlin), "07:00")
    }
}
