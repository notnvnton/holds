import XCTest
@testable import SyncCore

final class DayLayoutTests: XCTestCase {

    private func item(_ title: String, _ start: String, _ end: String, allDay: Bool = false) -> DayItem {
        DayItem(kind: .work, title: title, interval: slot(start, end), isAllDay: allDay)
    }

    private func layout(_ items: [DayItem]) -> [String: (column: Int, columns: Int)] {
        var result: [String: (column: Int, columns: Int)] = [:]
        for placed in DayLayout.place(items) {
            result[placed.item.title] = (placed.column, placed.columns)
        }
        return result
    }

    func testSeparateEventsUseTheFullWidth() {
        let placed = layout([
            item("Weekly sync", "2026-11-19 09:30", "2026-11-19 10:00"),
            item("Dentist", "2026-11-19 15:00", "2026-11-19 16:00"),
        ])
        XCTAssertEqual(placed["Weekly sync"]?.columns, 1)
        XCTAssertEqual(placed["Dentist"]?.columns, 1)
    }

    func testOverlappingEventsSitSideBySide() {
        let placed = layout([
            item("Sport", "2026-11-19 12:30", "2026-11-19 14:30"),
            item("Interview", "2026-11-19 13:00", "2026-11-19 14:00"),
        ])
        XCTAssertEqual(placed["Sport"]?.column, 0)
        XCTAssertEqual(placed["Interview"]?.column, 1)
        XCTAssertEqual(placed["Sport"]?.columns, 2)
        XCTAssertEqual(placed["Interview"]?.columns, 2)
    }

    func testAFreedColumnIsReusedInsideAGroup() {
        let placed = layout([
            item("A", "2026-11-19 10:00", "2026-11-19 12:00"),
            item("B", "2026-11-19 11:00", "2026-11-19 13:00"),
            item("C", "2026-11-19 12:00", "2026-11-19 13:00"),
        ])
        XCTAssertEqual(placed["A"]?.column, 0)
        XCTAssertEqual(placed["B"]?.column, 1)
        XCTAssertEqual(placed["C"]?.column, 0)
        XCTAssertEqual(Set([placed["A"]?.columns, placed["B"]?.columns, placed["C"]?.columns]), [2])
    }

    func testBackToBackEventsDoNotCountAsOverlapping() {
        let placed = layout([
            item("First", "2026-11-19 10:00", "2026-11-19 11:00"),
            item("Second", "2026-11-19 11:00", "2026-11-19 12:00"),
        ])
        XCTAssertEqual(placed["First"]?.columns, 1)
        XCTAssertEqual(placed["Second"]?.columns, 1)
    }

    func testAllDayItemsAreLeftOut() {
        let placed = DayLayout.place([
            item("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", allDay: true),
            item("Dentist", "2026-11-19 15:00", "2026-11-19 16:00"),
        ])
        XCTAssertEqual(placed.map(\.item.title), ["Dentist"])
    }
}
