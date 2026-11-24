import CoreGraphics
import Foundation
import XCTest
import HoldsUI
import SyncCore

/// Ids that stay with their event, and taps that find the right event.
final class GridEntryTests: XCTestCase {

    private let day: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 18))!
    }()

    private func time(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
        day.addingTimeInterval(TimeInterval(dayOffset * 86_400 + hour * 3600 + minute * 60))
    }

    private func work(_ id: String, _ start: Date, _ end: Date) -> DayItem {
        DayItem(kind: .work, title: id, interval: Interval(start: start, end: end), isAllDay: false, eventID: id)
    }

    /// Day view on iPhone: 46 points per hour, labels 38, gap 8.
    private let phoneDay = GridMetrics(hourHeight: 46, labelWidth: 38, gap: 8)

    func testDeletingAnEventKeepsTheOthersIds() {
        let a = work("a", time(9), time(10))
        let b = work("b", time(11), time(12))
        let c = work("c", time(13), time(14))
        let before = GridEntry.entries(for: [a, b, c])
        let after = GridEntry.entries(for: [a, c])
        XCTAssertEqual(before.first { $0.item == c }?.id, after.first { $0.item == c }?.id)
        XCTAssertEqual(before.first { $0.item == a }?.id, after.first { $0.item == a }?.id)
    }

    func testIdenticalEventsGetDifferentIds() {
        let a = work("a", time(9), time(10))
        let entries = GridEntry.entries(for: [a, a])
        XCTAssertEqual(entries.count, 2)
        XCTAssertNotEqual(entries[0].id, entries[1].id)
    }

    func testAllDayEventsAreLeftOut() {
        let allDay = DayItem(kind: .work, title: "Trip", interval: Interval(start: time(0), end: time(24)),
                             isAllDay: true, eventID: "t")
        XCTAssertTrue(GridEntry.entries(for: [allDay]).isEmpty)
    }

    func testTapInsideAnEventFindsIt() {
        let entries = GridEntry.entries(for: [work("a", time(10), time(11))])
        let map = GridHitMap(days: [entries], dayStarts: [day], metrics: phoneDay, totalWidth: 366)
        // 10:00 to 11:00 sits from y 460.5, 45 points tall, from x 46.
        XCTAssertEqual(map.id(at: CGPoint(x: 100, y: 480)), entries[0].id)
        XCTAssertEqual(map.id(at: CGPoint(x: 47, y: 461)), entries[0].id)
    }

    func testTapJustBelowAShortEventStillFindsIt() {
        let entries = GridEntry.entries(for: [work("a", time(10), time(10, 15))])
        let map = GridHitMap(days: [entries], dayStarts: [day], metrics: phoneDay, totalWidth: 366)
        // The event ends at y 471: 4 points below is close enough, 10 is not.
        XCTAssertEqual(map.id(at: CGPoint(x: 100, y: 475)), entries[0].id)
        XCTAssertNil(map.id(at: CGPoint(x: 100, y: 481)))
    }

    func testTapOnEmptyTimeFindsNothing() {
        let entries = GridEntry.entries(for: [work("a", time(10), time(11))])
        let map = GridHitMap(days: [entries], dayStarts: [day], metrics: phoneDay, totalWidth: 366)
        XCTAssertNil(map.id(at: CGPoint(x: 100, y: 300)))
        // Over the hour labels, left of the grid.
        XCTAssertNil(map.id(at: CGPoint(x: 20, y: 480)))
    }

    func testTapPicksTheRightOneOfTwoSideBySide() {
        let entries = GridEntry.entries(for: [work("c", time(13), time(14)), work("d", time(13), time(14))])
        let map = GridHitMap(days: [entries], dayStarts: [day], metrics: phoneDay, totalWidth: 366)
        let d = entries.first { $0.item.title == "d" }?.id
        let c = entries.first { $0.item.title == "c" }?.id
        // Two columns of 160 points: c from x 46, d from x 206.
        XCTAssertEqual(map.id(at: CGPoint(x: 250, y: 620)), d)
        XCTAssertEqual(map.id(at: CGPoint(x: 100, y: 620)), c)
    }

    func testTapFindsTheEventOnTheSecondOfThreeDays() {
        let metrics = GridMetrics(hourHeight: 40, labelWidth: 32, gap: 8)
        let second = time(0, dayOffset: 1)
        let entries = GridEntry.entries(for: [work("b", time(10, dayOffset: 1), time(11, dayOffset: 1))])
        let map = GridHitMap(days: [[], entries, []], dayStarts: [day, second, time(0, dayOffset: 2)],
                             metrics: metrics, totalWidth: 366)
        // Days are (366 - 40) / 3 wide: the second starts at x 148.7.
        XCTAssertEqual(map.id(at: CGPoint(x: 180, y: 420)), entries[0].id)
        XCTAssertNil(map.id(at: CGPoint(x: 100, y: 420)))
    }
}
