import XCTest
@testable import SyncCore

/// Build 6B: Small's "N more things planned" line (mockup iWidget2, 2026-11-28).
final class WidgetMoreTests: XCTestCase {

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
                     _ status: WidgetSnapshot.Status) -> WidgetSnapshot.Item {
        WidgetSnapshot.Item(title: title, start: at(start), end: at(end), isAllDay: false, status: status)
    }

    /// Anton's Home Screen on 28 Nov: a reminder at noon, then one plan.
    func testRestIsWhatComesAfterTheNextRow() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 01:30"), items: [
            row("Reply about the keys", "2026-11-28 12:00", "2026-11-28 12:00", .reminder),
            row("Sport", "2026-11-28 13:00", "2026-11-28 15:00", .blocked),
        ])
        let now = at("2026-11-28 01:36")

        XCTAssertEqual(snapshot.next(at: now, calendar: berlin)?.title, "Reply about the keys")
        XCTAssertEqual(snapshot.rest(at: now, calendar: berlin).map(\.title), ["Sport"])
        XCTAssertEqual(snapshot.rest(at: now, calendar: berlin).count, snapshot.moreAfterNext(at: now, calendar: berlin))
    }

    /// Something on now is neither next nor in the rest.
    func testRestLeavesOutWhatIsGoingOn() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), items: [
            row("Sport", "2026-11-19 12:30", "2026-11-19 14:30", .blocked),
            row("Dentist", "2026-11-19 15:00", "2026-11-19 16:00", .blocked),
            row("Campaign review", "2026-11-19 17:00", "2026-11-19 18:00", .work),
            row("Pay the bill", "2026-11-19 19:00", "2026-11-19 19:00", .reminder),
        ])
        let rest = snapshot.rest(at: at("2026-11-19 14:10"), calendar: berlin)
        XCTAssertEqual(rest.map(\.title), ["Campaign review", "Pay the bill"])
        XCTAssertTrue(snapshot.rest(at: at("2026-11-19 18:30"), calendar: berlin).isEmpty)
    }

    func testMoreLineWording() {
        XCTAssertEqual(WidgetSnapshot.moreLine(1), "1 more thing planned")
        XCTAssertEqual(WidgetSnapshot.moreLine(2), "2 more things planned")
    }
}
