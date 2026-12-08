import XCTest
@testable import SyncCore

/// The working locations of one day, in the order the row above it shows them.
final class WorkPlaceTests: XCTestCase {
    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        return calendar
    }

    private func place(_ kind: WorkPlace.Kind, _ from: String, _ to: String, name: String = "",
                       allDay: Bool = false) -> WorkPlace {
        WorkPlace(kind: kind, name: name, start: at(from), end: at(to), isAllDay: allDay)
    }

    func testTheWholeDayFirstThenByStartAndEachOnce() {
        let office = place(.office, "2026-12-08 00:00", "2026-12-08 13:00")
        let home = place(.home, "2026-12-08 13:00", "2026-12-09 00:00")
        let away = place(.other, "2026-12-08 00:00", "2026-12-09 00:00", name: "Lisbon", allDay: true)
        let tomorrow = place(.home, "2026-12-09 00:00", "2026-12-10 00:00", allDay: true)
        XCTAssertEqual(WorkPlace.on(at("2026-12-08 10:00"), [home, tomorrow, office, away, office], calendar: berlin),
                       [away, office, home])
        XCTAssertEqual(WorkPlace.on(at("2026-12-09 10:00"), [home, tomorrow], calendar: berlin), [tomorrow],
                       "a place that ends at midnight is not on the next day")
        XCTAssertEqual(WorkPlace.on(at("2026-12-11 10:00"), [home, tomorrow], calendar: berlin), [])
    }
}
