import XCTest
import SyncCore
@testable import HoldsUI

/// How the row above the day names a working location.
final class PlaceTextTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }
    private let locale = Locale(identifier: "en_GB")

    private func at(_ hour: Int, day: Int = 8) -> Date {
        berlin.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? .distantPast
    }

    private func place(_ kind: WorkPlace.Kind, _ from: Date, _ to: Date, name: String = "",
                       allDay: Bool = false) -> WorkPlace {
        WorkPlace(kind: kind, name: name, start: from, end: to, isAllDay: allDay)
    }

    func testWords() {
        XCTAssertEqual(PlaceText.word(place(.home, at(0), at(24), name: "Flat 3")), "Home", "home has no name of its own")
        XCTAssertEqual(PlaceText.word(place(.office, at(0), at(24), name: " ")), "Office")
        XCTAssertEqual(PlaceText.word(place(.office, at(0), at(24), name: "Main building")), "Main building")
        XCTAssertEqual(PlaceText.word(place(.other, at(0), at(24))), "", "no name: the pin alone")
        XCTAssertEqual(PlaceText.spoken(place(.other, at(0), at(24)), on: at(10)), "Work place")
        XCTAssertEqual(PlaceText.word(place(.other, at(0), at(24), name: "Lisbon")), "Lisbon")
    }

    func testTimeOnlyWhenThePlaceCoversPartOfTheDay() {
        let day = at(10)
        func text(_ place: WorkPlace) -> String { PlaceText.text(place, on: day, calendar: berlin, locale: locale) }
        XCTAssertEqual(text(place(.office, at(0), at(0, day: 9), allDay: true)), "Office")
        XCTAssertEqual(text(place(.office, at(0), at(0, day: 9))), "Office")
        XCTAssertEqual(text(place(.office, at(0), at(13))), "Office until 13:00")
        XCTAssertEqual(text(place(.home, at(13), at(0, day: 9))), "Home from 13:00")
        XCTAssertEqual(text(place(.office, at(10), at(13))), "Office 10:00 to 13:00")
        XCTAssertEqual(text(place(.home, at(20, day: 7), at(13))), "Home until 13:00", "begun the day before")
        XCTAssertEqual(text(place(.other, at(0), at(13))), "until 13:00", "the pin and its time")
    }

    func testSymbols() {
        XCTAssertEqual(PlaceText.symbol(.home), "house")
        XCTAssertEqual(PlaceText.symbol(.office), "building.2")
        XCTAssertEqual(PlaceText.symbol(.other), "mappin")
    }
}
