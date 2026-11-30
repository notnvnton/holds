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

    // Build 6E: Small shows up to two rows (mockup S6eWidgetSmall, variant A).

    func testHiddenLineWording() {
        XCTAssertEqual(WidgetSnapshot.hiddenLine(1, until: "22:00"), "+1 more, until 22:00")
        XCTAssertEqual(WidgetSnapshot.hiddenLine(2, until: "22:00"), "+2 more, until 22:00")
    }

    /// Anton's Home Screen at 16:03: two reminders at 22:00, both fit.
    func testTwoThingsAreBothShown() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 16:00"), items: [
            row("Pick up dry cleaning", "2026-11-28 22:00", "2026-11-28 22:00", .reminder),
            row("Reply to Max", "2026-11-28 22:00", "2026-11-28 22:00", .reminder),
        ])
        let small = snapshot.smallRows(at: at("2026-11-28 16:03"), calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Pick up dry cleaning", "Reply to Max"])
        XCTAssertTrue(small.hidden.isEmpty)
        XCTAssertNil(small.hiddenUntil)
    }

    /// Four things: two rows and "+2 more, until 22:00".
    func testFourThingsShowTwoAndHideTwo() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 13:00"), items: [
            row("Dentist", "2026-11-28 14:00", "2026-11-28 15:00", .blocked),
            row("Weekly sync", "2026-11-28 15:30", "2026-11-28 16:00", .work),
            row("Run", "2026-11-28 18:00", "2026-11-28 19:00", .blocked),
            row("Pick up dry cleaning", "2026-11-28 22:00", "2026-11-28 22:00", .reminder),
        ])
        let small = snapshot.smallRows(at: at("2026-11-28 13:10"), calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Dentist", "Weekly sync"])
        XCTAssertEqual(small.hidden.map(\.title), ["Run", "Pick up dry cleaning"])
        XCTAssertEqual(small.hiddenUntil, at("2026-11-28 22:00"))
    }

    /// "until" is the latest end, not the end of the last hidden row.
    func testHiddenUntilIsTheLatestEnd() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 09:00"), items: [
            row("Dentist", "2026-11-28 10:00", "2026-11-28 11:00", .blocked),
            row("Weekly sync", "2026-11-28 11:30", "2026-11-28 12:00", .work),
            row("Trip", "2026-11-28 13:00", "2026-11-28 23:00", .blocked),
            row("Pay the bill", "2026-11-28 20:00", "2026-11-28 20:00", .reminder),
        ])
        let small = snapshot.smallRows(at: at("2026-11-28 09:30"), calendar: berlin)
        XCTAssertEqual(small.hidden.count, 2)
        XCTAssertEqual(small.hiddenUntil, at("2026-11-28 23:00"))
    }

    /// Build 6M: something on now is the first row until it ends.
    func testWhatIsGoingOnComesFirst() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), items: [
            row("Sport", "2026-11-19 12:30", "2026-11-19 14:30", .blocked),
            row("Dentist", "2026-11-19 15:00", "2026-11-19 16:00", .blocked),
        ])
        let small = snapshot.smallRows(at: at("2026-11-19 14:10"), calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Sport", "Dentist"])
        XCTAssertTrue(small.hidden.isEmpty)
        XCTAssertEqual(snapshot.smallRows(at: at("2026-11-19 14:30"), calendar: berlin).shown.map(\.title), ["Dentist"])
        XCTAssertTrue(snapshot.smallRows(at: at("2026-11-19 16:30"), calendar: berlin).shown.isEmpty)
    }

    /// Anton's Home Screen at 15:01 on 29 Nov: Sport on, two reminders at 22:00.
    func testSportStaysWhileItIsOn() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 14:50"), items: [
            row("Sport", "2026-11-29 14:30", "2026-11-29 16:30", .blocked),
            row("Buy cream", "2026-11-29 22:00", "2026-11-29 22:00", .reminder),
            row("Reply", "2026-11-29 22:00", "2026-11-29 22:00", .reminder),
        ])
        let small = snapshot.smallRows(at: at("2026-11-29 15:01"), calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Sport", "Buy cream"])
        XCTAssertEqual(small.hidden.map(\.title), ["Reply"])
        let large = snapshot.largeTodayRows(at: at("2026-11-29 15:01"), calendar: berlin)
        XCTAssertEqual(large.shown.map(\.title), ["Sport", "Buy cream", "Reply"])
    }

    /// A reminder whose time has come is not "now": it has no length.
    func testReminderIsNeverNow() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-29 09:00"), items: [
            row("Call", "2026-11-29 14:00", "2026-11-29 14:30", .reminder),
            row("Dentist", "2026-11-29 15:00", "2026-11-29 16:00", .blocked),
        ])
        let small = snapshot.smallRows(at: at("2026-11-29 14:10"), calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Dentist"])
    }

    /// With the stale line Small keeps one row, the rest goes under "+N more".
    func testLimitOneHidesTheRest() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 08:00"), items: [
            row("Dentist", "2026-11-28 14:00", "2026-11-28 15:00", .blocked),
            row("Weekly sync", "2026-11-28 15:30", "2026-11-28 16:00", .work),
        ])
        let small = snapshot.smallRows(at: at("2026-11-28 13:00"), limit: 1, calendar: berlin)
        XCTAssertEqual(small.shown.map(\.title), ["Dentist"])
        XCTAssertEqual(small.hidden.map(\.title), ["Weekly sync"])
        XCTAssertEqual(small.hiddenUntil, at("2026-11-28 16:00"))
    }

    // Build 6Zh: Medium shows tomorrow by the same rule (mockup S6fWidgetMedium, variant A).

    /// Tomorrow's timed rows only: not all-day, not one that began today.
    func testTomorrowRowsLeaveOutAllDayAndTonight() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 16:30"), items: [
            row("Pick up dry cleaning", "2026-11-28 22:00", "2026-11-28 22:00", .reminder),
            row("Night train", "2026-11-28 23:00", "2026-11-29 07:00", .blocked),
            WidgetSnapshot.Item(title: "First Advent Sunday", start: at("2026-11-29 00:00"),
                                end: at("2026-11-30 00:00"), isAllDay: true, status: .work),
            row("Water the plants", "2026-11-29 10:00", "2026-11-29 10:00", .reminder),
            row("Sport", "2026-11-29 13:00", "2026-11-29 15:00", .blocked),
        ])
        let tomorrow = snapshot.tomorrowRows(at: at("2026-11-28 16:35"), calendar: berlin)
        XCTAssertEqual(tomorrow.shown.map(\.title), ["Water the plants", "Sport"])
        XCTAssertTrue(tomorrow.hidden.isEmpty)
    }

    /// Four things tomorrow: two rows and "+2 more, until 18:00".
    func testTomorrowHidesTheRest() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-27 13:00"), items: [
            row("Campaign review", "2026-11-28 10:00", "2026-11-28 11:00", .work),
            row("Lunch with Lena", "2026-11-28 13:00", "2026-11-28 14:00", .pending),
            row("Run", "2026-11-28 17:00", "2026-11-28 18:00", .blocked),
            row("Call home", "2026-11-28 17:30", "2026-11-28 17:30", .reminder),
        ])
        let tomorrow = snapshot.tomorrowRows(at: at("2026-11-27 13:00"), calendar: berlin)
        XCTAssertEqual(tomorrow.shown.map(\.title), ["Campaign review", "Lunch with Lena"])
        XCTAssertEqual(tomorrow.hidden.count, 2)
        XCTAssertEqual(tomorrow.hiddenUntil, at("2026-11-28 18:00"))
    }

    /// Nothing tomorrow, and the day after does not count.
    func testFreeTomorrow() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-28 16:30"), items: [
            row("Sport", "2026-11-30 13:00", "2026-11-30 15:00", .blocked),
        ])
        XCTAssertTrue(snapshot.tomorrowRows(at: at("2026-11-28 16:35"), calendar: berlin).shown.isEmpty)
    }
}
