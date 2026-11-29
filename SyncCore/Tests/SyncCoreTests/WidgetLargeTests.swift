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

    func testFourRowsGiveTwoAndTheHiddenLine() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            row("A", "2026-11-29 13:00", "2026-11-29 14:00"),
            row("B", "2026-11-29 15:00", "2026-11-29 20:30"),
            row("C", "2026-11-29 16:00", "2026-11-29 17:00"),
            row("D", "2026-11-29 18:00", "2026-11-29 19:00"),
        ])
        let today = snapshot.largeTodayRows(at: at("2026-11-29 12:00"), calendar: berlin)
        XCTAssertEqual(today.shown.map(\.title), ["A", "B"])
        XCTAssertEqual(today.hidden.map(\.title), ["C", "D"])
        XCTAssertEqual(today.hiddenUntil, at("2026-11-29 19:00"))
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
