import XCTest
@testable import HoldsUI

/// Build 6P: reminders and events share the width where they meet.
final class DayShareTests: XCTestCase {

    func testReminderAtAMeetingsStartStandsBesideIt() {
        // Lunch 13:30 to 14:30 at 36 pt an hour; a reminder at 13:30, 18 pt tall.
        let result = DayShare.slots(events: [(486, 521)], reminders: [486], rowHeight: 18)
        XCTAssertEqual(result.events, [DayShare.Slot(column: 0, columns: 2)])
        XCTAssertEqual(result.reminders, [DayShare.Slot(column: 1, columns: 2)])
    }

    func testThingsApartKeepTheirOwnLayout() {
        let result = DayShare.slots(events: [(486, 521), (500, 540)], reminders: [612, 612], rowHeight: 18)
        XCTAssertEqual(result.events, [nil, nil])
        XCTAssertEqual(result.reminders, [nil, nil])
    }

    func testAMeetingAfterTheReminderTakesItsColumn() {
        // Lunch 13:30 to 14:30, a reminder at 13:30 (half an hour tall), Sport
        // from 14:00: Sport starts where the reminder's row ends, under it.
        let result = DayShare.slots(events: [(486, 521), (504, 557)], reminders: [486], rowHeight: 18)
        XCTAssertEqual(result.events, [DayShare.Slot(column: 0, columns: 2), DayShare.Slot(column: 1, columns: 2)])
        XCTAssertEqual(result.reminders, [DayShare.Slot(column: 1, columns: 2)])
    }

    func testTwoMeetingsAndAReminderTakeThreeColumns() {
        // Lunch 13:30 to 14:30, Sport 13:45 to 15:30, a reminder at 13:30.
        let result = DayShare.slots(events: [(486, 521), (495, 557)], reminders: [486], rowHeight: 18)
        XCTAssertEqual(result.events, [DayShare.Slot(column: 0, columns: 3), DayShare.Slot(column: 2, columns: 3)])
        XCTAssertEqual(result.reminders, [DayShare.Slot(column: 1, columns: 3)])
    }

    func testAColumnFreedEarlierIsUsedAgain() {
        // A long plan 13:00 to 17:00; reminders at 13:30 and 15:00 both go beside it.
        let result = DayShare.slots(events: [(468, 611)], reminders: [486, 540], rowHeight: 18)
        XCTAssertEqual(result.events, [DayShare.Slot(column: 0, columns: 2)])
        XCTAssertEqual(result.reminders, [DayShare.Slot(column: 1, columns: 2), DayShare.Slot(column: 1, columns: 2)])
    }
}
