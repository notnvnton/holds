import CoreGraphics
import Foundation
import XCTest
import HoldsUI
import SyncCore

/// The day grid's geometry. These numbers must not change when the grid
/// moves into the big window: they are what made plans look true to time.
final class GridMetricsTests: XCTestCase {

    private let metrics = GridMetrics()  // 36 points per hour, labels 38, gap 4

    private let day: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 18))!
    }()

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        day.addingTimeInterval(TimeInterval(hour * 3600 + minute * 60))
    }

    func testQuarterHourIsAQuarterOfAnHourTall() {
        let box = metrics.rect(for: Interval(start: time(10), end: time(10, 15)), dayStart: day, width: 200)
        XCTAssertEqual(box.minY, 360.5, accuracy: 0.001)
        XCTAssertEqual(box.height, 8, accuracy: 0.001)  // 9 points minus the 1-point gap
        let half = metrics.rect(for: Interval(start: time(10), end: time(10, 30)), dayStart: day, width: 200)
        XCTAssertEqual(half.height, 17, accuracy: 0.001)
    }

    func testVeryShortPlansStayVisible() {
        let box = metrics.rect(for: Interval(start: time(10), end: time(10, 5)), dayStart: day, width: 200)
        XCTAssertEqual(box.height, 6, accuracy: 0.001)
    }

    func testPlanPastMidnightIsCutAtTheEndOfTheDay() {
        let box = metrics.rect(for: Interval(start: time(23, 30), end: time(25)), dayStart: day, width: 200)
        XCTAssertEqual(box.minY, 23.5 * 36 + 0.5, accuracy: 0.001)
        XCTAssertEqual(box.height, 17, accuracy: 0.001)
    }

    func testOverlappingPlansShareTheWidth() {
        let box = metrics.rect(for: Interval(start: time(15), end: time(16)), dayStart: day,
                               column: 1, columns: 2, width: 200)
        XCTAssertEqual(box.minX, 142, accuracy: 0.001)   // 38 + 4 + 100
        XCTAssertEqual(box.width, 98, accuracy: 0.001)   // 100 minus 2
    }

    func testDragSnapsToQuarterHours() {
        XCTAssertEqual(metrics.snappedMinutes(forDistance: 4), 0)
        XCTAssertEqual(metrics.snappedMinutes(forDistance: 20), 30)
        XCTAssertEqual(metrics.snappedMinutes(forDistance: -36), -60)
    }

    func testMoveStaysInsideTheDay() {
        // 23:00 to 23:45 can go at most 15 minutes later.
        XCTAssertEqual(metrics.clamp(minutes: 60, start: time(23), end: time(23, 45), dayStart: day), 15)
        // 00:30 can go at most 30 minutes earlier.
        XCTAssertEqual(metrics.clamp(minutes: -60, start: time(0, 30), end: time(1), dayStart: day), -30)
        XCTAssertEqual(metrics.clamp(minutes: 45, start: time(10), end: time(11), dayStart: day), 45)
    }

    func testTimeUnderThePointer() {
        XCTAssertEqual(metrics.minutes(atY: 365), 600)        // 10:08 rounds down to 10:00
        XCTAssertEqual(metrics.minutes(atY: nil), 9 * 60)     // no pointer: 09:00
        XCTAssertEqual(metrics.minutes(atY: -10), 0)
        XCTAssertEqual(metrics.minutes(atY: 36 * 30), 23 * 60) // never later than 23:00
    }
}
