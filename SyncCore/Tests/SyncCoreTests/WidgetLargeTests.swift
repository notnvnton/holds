import XCTest
@testable import SyncCore

/// Build 6L: Large with tomorrow (mockup S6lOnbWidget, variant A, Anton
/// 2026-11-29 12:05). Three lines in each half.
final class WidgetLargeTests: XCTestCase {

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func at(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func row(_ title: String, _ start: String, _ end: String,
                     _ status: WidgetSnapshot.Status = .blocked) -> WidgetSnapshot.Item {
        WidgetSnapshot.Item(title: title, start: at(start), end: at(end), isAllDay: false, status: status)
    }

    private func allDay(_ title: String, _ day: String) -> WidgetSnapshot.Item {
        WidgetSnapshot.Item(title: title, start: at("\(day) 00:00"),
                            end: at("\(day) 00:00").addingTimeInterval(86_400), isAllDay: true, status: .work)
    }

    /// The all-day chips take a line: three rows and chips make four lines,
    /// tomorrow has two, its chips and its first row.
    func testAllDayChipsTakeALine() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            allDay("Release freeze", "2026-11-29"),
            row("Lunch", "2026-11-29 13:00", "2026-11-29 14:00"),
            row("Review", "2026-11-29 15:00", "2026-11-29 16:00", .work),
            row("Run", "2026-11-29 18:00", "2026-11-29 19:00"),
            allDay("Anna’s birthday", "2026-11-30"),
            row("Standup", "2026-11-30 09:30", "2026-11-30 10:00", .work),
            row("Deutsch", "2026-11-30 14:00", "2026-11-30 15:30"),
        ])
        XCTAssertEqual(snapshot.allDay(on: at("2026-11-29 12:00"), calendar: berlin).map(\.title), ["Release freeze"])
        let split = snapshot.largeSplit(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertTrue(split.todayChips)
        XCTAssertEqual(split.todayLines, 4)
        XCTAssertEqual(split.today.shown.map(\.title), ["Lunch", "Review", "Run"])
        XCTAssertTrue(split.tomorrowChips)
        XCTAssertEqual(split.tomorrow?.shown.map(\.title), ["Standup"], "one row line left under the chips")
    }

    /// One line left for tomorrow: its first row, no chips.
    func testOneLineLeftHasNoChips() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            allDay("Release freeze", "2026-11-29"),
            row("A", "2026-11-29 13:00", "2026-11-29 13:30"),
            row("B", "2026-11-29 14:00", "2026-11-29 14:30"),
            row("C", "2026-11-29 15:00", "2026-11-29 15:30"),
            row("D", "2026-11-29 16:00", "2026-11-29 16:30"),
            allDay("Anna’s birthday", "2026-11-30"),
            row("Standup", "2026-11-30 09:30", "2026-11-30 10:00", .work),
        ])
        let split = snapshot.largeSplit(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(split.todayLines, 5)
        XCTAssertFalse(split.tomorrowChips)
        XCTAssertEqual(split.tomorrow?.shown.map(\.title), ["Standup"])
    }

    func testThreeRowsAreAllShown() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            row("Pick up dry cleaning", "2026-11-29 17:00", "2026-11-29 17:00", .reminder),
            row("Dinner with Lena", "2026-11-29 19:00", "2026-11-29 21:00"),
            row("Filters", "2026-11-29 22:00", "2026-11-29 22:00", .reminder),
        ])
        let today = snapshot.largeTodayRows(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(today.shown.map(\.title), ["Pick up dry cleaning", "Dinner with Lena", "Filters"])
        XCTAssertTrue(today.hidden.isEmpty)
    }

    /// 6O: four rows today take four lines, tomorrow gets the two left.
    func testFourRowsTodayLeaveTwoLinesForTomorrow() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            row("A", "2026-11-29 13:00", "2026-11-29 14:00"),
            row("B", "2026-11-29 15:00", "2026-11-29 20:30"),
            row("C", "2026-11-29 16:00", "2026-11-29 17:00"),
            row("D", "2026-11-29 18:00", "2026-11-29 19:00"),
            row("Lunch", "2026-11-30 13:30", "2026-11-30 14:30", .work),
            row("Sport", "2026-11-30 14:00", "2026-11-30 15:30"),
            row("Talk", "2026-11-30 17:30", "2026-11-30 19:00"),
        ])
        let split = snapshot.largeSplit(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(split.todayLines, 4)
        XCTAssertEqual(split.today.shown.map(\.title), ["A", "B", "C", "D"])
        XCTAssertTrue(split.today.hidden.isEmpty)
        XCTAssertEqual(split.tomorrow?.shown.map(\.title), ["Lunch"])
        XCTAssertEqual(split.tomorrow?.hidden.count, 2)
    }

    /// 6O: a full day hides tomorrow; today keeps five rows and "+N more".
    func testFullDayHidesTomorrow() {
        let titles = ["A", "B", "C", "D", "E", "F", "G"]
        var items = titles.enumerated().map { index, title in
            row(title, "2026-11-29 \(13 + index):00", "2026-11-29 \(13 + index):30")
        }
        items.append(row("Lunch", "2026-11-30 13:30", "2026-11-30 14:30", .work))
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: items)
        let split = snapshot.largeSplit(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(split.todayLines, 6)
        XCTAssertEqual(split.today.shown.map(\.title), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(split.today.hidden.map(\.title), ["F", "G"])
        XCTAssertNil(split.tomorrow)
    }

    /// 6O: five rows today leave one line: tomorrow's first row alone.
    func testOneLineLeftShowsTomorrowsFirstRowOnly() {
        let titles = ["A", "B", "C", "D", "E"]
        var items = titles.enumerated().map { index, title in
            row(title, "2026-11-29 \(13 + index):00", "2026-11-29 \(13 + index):30")
        }
        items.append(row("Lunch", "2026-11-30 13:30", "2026-11-30 14:30", .work))
        items.append(row("Sport", "2026-11-30 14:00", "2026-11-30 15:30"))
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: items)
        let split = snapshot.largeSplit(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(split.todayLines, 5)
        XCTAssertEqual(split.tomorrow?.shown.map(\.title), ["Lunch"])
        XCTAssertEqual(split.tomorrow?.hidden.count, 0)
    }

    /// 6O: as today ends, tomorrow rises a line at a time, never past the middle.
    func testTomorrowRisesAsTodayEndsButStopsAtTheMiddle() {
        let titles = ["A", "B", "C", "D", "E", "F"]
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: titles.enumerated().map { index, title in
            row(title, "2026-11-29 \(13 + index):00", "2026-11-29 \(13 + index):30")
        })
        let lines = ["12:00", "13:45", "14:45", "15:45", "16:45", "18:45"].map {
            snapshot.largeSplit(at: at("2026-11-29 \($0)"), calendar: berlin).todayLines
        }
        XCTAssertEqual(lines, [6, 5, 4, 3, 3, 3])
    }

    func testTomorrowHalfKeepsOnlyTomorrow() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            row("Tonight", "2026-11-29 20:00", "2026-11-29 21:00"),
            row("Team sync", "2026-11-30 10:00", "2026-11-30 10:30", .work),
            row("Dentist", "2026-11-30 15:00", "2026-11-30 16:00"),
            row("Gym", "2026-11-30 18:00", "2026-11-30 19:00"),
            row("Call", "2026-11-30 19:00", "2026-11-30 19:30", .reminder),
        ])
        let tomorrow = snapshot.largeTomorrowRows(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(tomorrow.shown.map(\.title), ["Team sync", "Dentist"])
        XCTAssertEqual(tomorrow.hidden.count, 2)
    }
}
