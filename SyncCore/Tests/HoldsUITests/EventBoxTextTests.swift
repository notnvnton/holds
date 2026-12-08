import XCTest
import SyncCore
@testable import HoldsUI

/// The time line of an event's box.
final class EventBoxTextTests: XCTestCase {
    private func item(allDay: Bool) -> DayItem {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let end = allDay ? day.addingTimeInterval(86_400) : day.addingTimeInterval(10.5 * 3600)
        let start = allDay ? day : day.addingTimeInterval(9.5 * 3600)
        return DayItem(kind: .work, title: "Test", interval: Interval(start: start, end: end), isAllDay: allDay)
    }

    func testAnAllDayEventSaysAllDay() {
        XCTAssertEqual(EventBox.timeText(item(allDay: true)), "All day", "not 12:00 AM to 11:59 PM")
        XCTAssertEqual(EventBox.timeText(item(allDay: false)),
                       ClockText.range(item(allDay: false).interval.start, item(allDay: false).interval.end))
    }
}
