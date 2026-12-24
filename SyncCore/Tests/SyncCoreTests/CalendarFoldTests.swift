import XCTest
@testable import SyncCore

final class CalendarFoldTests: XCTestCase {
    private let ids = ["a", "b", "c", "d", "e", "f"]

    func testOnlyTickedCalendarsShow() {
        let rows = CalendarFold().rows(ids, ticked: ["b", "e"])
        XCTAssertEqual(rows.shown, ["b", "e"])
        XCTAssertEqual(rows.hidden, 4)
        XCTAssertTrue(rows.hasRow)
    }

    func testOpeningKeepsTheTickedOnesOnTop() {
        var fold = CalendarFold()
        fold.toggle(ticked: ["b", "e"])
        let rows = fold.rows(ids, ticked: ["b", "e"])
        XCTAssertEqual(rows.shown, ["b", "e", "a", "c", "d", "f"])
        XCTAssertEqual(rows.hidden, 0)
        XCTAssertTrue(rows.hasRow)
    }

    func testNothingMovesWhileOpen() {
        var fold = CalendarFold()
        fold.toggle(ticked: ["b", "e"])
        let before = fold.rows(ids, ticked: ["b", "e"]).shown
        fold.hold(ids, ticked: ["b", "e"])
        XCTAssertEqual(fold.rows(ids, ticked: ["b", "d"]).shown, before)
    }

    func testAnUntickedCalendarStaysWhileFolded() {
        var fold = CalendarFold()
        fold.hold(ids, ticked: ["b", "e"])
        XCTAssertEqual(fold.rows(ids, ticked: ["b"]).shown, ["b", "e"])
    }

    func testFoldingAgainShowsWhatWasTickedMeanwhile() {
        var fold = CalendarFold()
        fold.toggle(ticked: ["b"])
        fold.toggle(ticked: ["b", "d"])
        XCTAssertEqual(fold.rows(ids, ticked: ["b", "d"]).shown, ["b", "d"])
    }

    func testAShortRestIsNotHidden() {
        let rows = CalendarFold().rows(["a", "b", "c", "d"], ticked: ["b", "d"])
        XCTAssertEqual(rows.shown, ["b", "d", "a", "c"])
        XCTAssertFalse(rows.hasRow)
    }

    /// Nothing ticked: the whole list, and it stays after the first tick.
    func testTheFirstTickDoesNotFoldTheList() {
        var fold = CalendarFold()
        XCTAssertEqual(fold.rows(ids, ticked: []).shown, ids)
        fold.hold(ids, ticked: [])
        XCTAssertEqual(fold.rows(ids, ticked: ["c"]).shown, ids)
    }

    func testTitles() {
        XCTAssertEqual(CalendarFold.title(hidden: 5), "5 more calendars")
        XCTAssertEqual(CalendarFold.title(hidden: 0), "Show fewer")
    }
}
