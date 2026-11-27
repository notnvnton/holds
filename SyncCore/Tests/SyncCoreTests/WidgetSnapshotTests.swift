import XCTest
@testable import SyncCore

final class WidgetSnapshotTests: XCTestCase {

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func row(_ title: String, _ start: String, _ end: String, _ status: WidgetSnapshot.Status,
                     allDay: Bool = false) -> WidgetSnapshot.Item {
        WidgetSnapshot.Item(title: title, start: at(start), end: at(end), isAllDay: allDay, status: status)
    }

    /// The day from the widget mockup: Thu 19 Nov, now 14:10, and one plan tomorrow.
    private func mockupDay(madeAt: String = "2026-11-19 14:05") -> WidgetSnapshot {
        WidgetSnapshot(madeAt: at(madeAt), items: [
            row("Weekly sync", "2026-11-19 09:30", "2026-11-19 10:00", .work),
            row("Sport", "2026-11-19 12:30", "2026-11-19 14:30", .blocked),
            row("Interview", "2026-11-19 13:00", "2026-11-19 14:00", .work),
            row("Dentist", "2026-11-19 15:00", "2026-11-19 16:00", .blocked),
            row("Campaign review", "2026-11-19 17:00", "2026-11-19 18:00", .work),
            row("Bouldering", "2026-11-19 19:00", "2026-11-19 20:00", .pending),
            row("Breakfast", "2026-11-20 08:00", "2026-11-20 09:00", .blocked),
        ])
    }

    func testNextSkipsWhatIsAlreadyGoingOn() {
        let snapshot = mockupDay()
        let now = at("2026-11-19 14:10")

        XCTAssertEqual(snapshot.next(at: now, calendar: berlin)?.title, "Dentist")
        XCTAssertEqual(snapshot.afterNext(at: now, calendar: berlin)?.title, "Campaign review")
        XCTAssertEqual(snapshot.moreAfterNext(at: now, calendar: berlin), 2)
        XCTAssertEqual(snapshot.upcoming(at: now, calendar: berlin).map(\.title),
                       ["Sport", "Dentist", "Campaign review", "Bouldering"])
    }

    func testTodayHoldsOnlyTodaysRowsAllDayFirst() {
        var items = mockupDay().items
        items.append(row("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", .notBlocked, allDay: true))
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), items: items)

        let today = snapshot.items(on: at("2026-11-19 14:10"), calendar: berlin)
        XCTAssertEqual(today.count, 7)
        XCTAssertEqual(today.first?.title, "Holiday")
        XCTAssertEqual(snapshot.items(on: at("2026-11-20 10:00"), calendar: berlin).map(\.title), ["Breakfast"])
    }

    func testSummaryCountsLikeMyDay() {
        let snapshot = mockupDay()

        let summary = snapshot.summary(on: at("2026-11-19 14:10"), now: at("2026-11-19 14:10"), calendar: berlin)
        XCTAssertEqual(summary, WidgetSnapshot.Summary(blocked: 2, pending: 1, meetings: 3))
    }

    func testPastPlanWithoutBlockNoLongerWaits() {
        let snapshot = mockupDay()

        let summary = snapshot.summary(on: at("2026-11-19 21:00"), now: at("2026-11-19 21:00"), calendar: berlin)
        XCTAssertEqual(summary.pending, 0)
    }

    func testStaleAfterSixHours() {
        let snapshot = mockupDay(madeAt: "2026-11-19 08:00")

        XCTAssertFalse(snapshot.isStale(at: at("2026-11-19 13:59")))
        XCTAssertTrue(snapshot.isStale(at: at("2026-11-19 14:00")))
    }

    func testEntryDatesFollowTheDay() {
        let snapshot = mockupDay()
        let now = at("2026-11-19 14:10")

        let dates = snapshot.entryDates(from: now, calendar: berlin)
        XCTAssertEqual(dates.first, now)
        XCTAssertTrue(dates.contains(at("2026-11-19 14:30")), "Sport ends")
        XCTAssertTrue(dates.contains(at("2026-11-19 15:00")), "Dentist starts")
        XCTAssertTrue(dates.contains(at("2026-11-20 00:00")), "midnight")
        XCTAssertTrue(dates.contains(at("2026-11-20 08:00")), "tomorrow")
        XCTAssertFalse(dates.contains(at("2026-11-19 14:00")), "already past")
        XCTAssertEqual(dates, dates.sorted())
        for (earlier, later) in zip(dates, dates.dropFirst()) {
            XCTAssertGreaterThanOrEqual(later.timeIntervalSince(earlier), WidgetSnapshot.minimumEntryGap)
        }
    }

    func testMomentsCloserThanFiveMinutesAreFolded() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), items: [
            row("Call", "2026-11-19 14:12", "2026-11-19 14:40", .work),
        ])

        let dates = snapshot.entryDates(from: at("2026-11-19 14:10"), calendar: berlin)
        XCTAssertFalse(dates.contains(at("2026-11-19 14:12")))
        XCTAssertTrue(dates.contains(at("2026-11-19 14:40")))
    }

    func testQuietWaitsWhileSomethingIsOn() {
        let snapshot = mockupDay()
        let now = at("2026-11-19 19:30")

        XCTAssertNil(snapshot.quiet(at: now, calendar: berlin))
        XCTAssertEqual(snapshot.goingOn(at: now, calendar: berlin)?.title, "Bouldering")
    }

    func testEveningAfterTheLastRowWithTomorrow() {
        let quiet = mockupDay().quiet(at: at("2026-11-19 20:30"), calendar: berlin)

        XCTAssertEqual(quiet?.mood, .evening)
        XCTAssertEqual(quiet?.hadRows, true)
        XCTAssertEqual(quiet?.tomorrow?.title, "Breakfast")
    }

    func testChillBeforeFive() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 08:00"), items: [
            row("Weekly sync", "2026-11-19 09:30", "2026-11-19 10:00", .work),
        ])

        let quiet = snapshot.quiet(at: at("2026-11-19 11:00"), calendar: berlin)
        XCTAssertEqual(quiet?.mood, .chill)
        XCTAssertNil(quiet?.tomorrow)
    }

    func testFreeDayWhenNothingTimedToday() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 08:00"), items: [
            row("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", .notBlocked, allDay: true),
            row("Breakfast", "2026-11-20 08:00", "2026-11-20 09:00", .blocked),
        ])

        let quiet = snapshot.quiet(at: at("2026-11-19 08:30"), calendar: berlin)
        XCTAssertEqual(quiet?.mood, .freeDay)
        XCTAssertEqual(quiet?.hadRows, false)
        XCTAssertEqual(quiet?.tomorrow?.title, "Breakfast")
    }

    func testEntryAtFiveTurnsTheLine() {
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 08:00"), items: [
            row("Weekly sync", "2026-11-19 09:30", "2026-11-19 10:00", .work),
        ])

        let dates = snapshot.entryDates(from: at("2026-11-19 11:00"), calendar: berlin)
        XCTAssertTrue(dates.contains(at("2026-11-19 17:00")))
        XCTAssertTrue(dates.contains(at("2026-11-20 17:00")))
    }

    func testReminderIsAMomentInTheDay() {
        let reminder = ReminderItem(id: "r1", title: "Reply to the guys", due: at("2026-11-19 11:00"), listTitle: "Reminders")
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 08:00"), dayItems: [], reminders: [reminder])

        XCTAssertEqual(snapshot.next(at: at("2026-11-19 10:00"), calendar: berlin)?.status, .reminder)
        XCTAssertNil(snapshot.quiet(at: at("2026-11-19 10:00"), calendar: berlin))
        XCTAssertNil(snapshot.goingOn(at: at("2026-11-19 11:00"), calendar: berlin))
        XCTAssertTrue(snapshot.upcoming(at: at("2026-11-19 11:30"), calendar: berlin).isEmpty)
        XCTAssertEqual(snapshot.summary(on: at("2026-11-19 10:00"), now: at("2026-11-19 10:00"), calendar: berlin),
                       WidgetSnapshot.Summary(blocked: 0, pending: 0, meetings: 0))
    }

    func testRemindersOfOneDay() {
        let all = [
            ReminderItem(id: "a", title: "Late", due: at("2026-11-19 18:00"), listTitle: ""),
            ReminderItem(id: "b", title: "Early", due: at("2026-11-19 09:00"), listTitle: ""),
            ReminderItem(id: "c", title: "Tomorrow", due: at("2026-11-20 09:00"), listTitle: ""),
        ]

        XCTAssertEqual(ReminderItem.on(at("2026-11-19 12:00"), in: all, calendar: berlin).map(\.title), ["Early", "Late"])
    }

    func testStatusesComeFromMyDay() {
        let items = DayModel.items(
            sources: [
                personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00"),
                personal("Bouldering", "2026-11-19 19:00", "2026-11-19 21:00"),
                personal("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", allDay: true),
            ],
            target: [
                block("b1", "2026-11-19 15:00", "2026-11-19 16:00"),
                meeting("m1", "Weekly sync", "2026-11-19 10:30", "2026-11-19 11:00"),
            ],
            settings: makeSettings(),
            from: at("2026-11-19 00:00"),
            to: at("2026-11-20 00:00")
        )

        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), dayItems: items)
        let status = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.title, $0.status) })
        XCTAssertEqual(status["Dentist"], .blocked)
        XCTAssertEqual(status["Bouldering"], .pending)
        XCTAssertEqual(status["Holiday"], .notBlocked)
        XCTAssertEqual(status["Weekly sync"], .work)
    }

    func testSnapshotSurvivesTheFile() throws {
        var items = mockupDay().items
        let ref = EventRef(calendarID: "cal-1", eventID: "ev:1", occurrenceStart: at("2026-11-19 15:00"))
        items.append(WidgetSnapshot.Item(title: "Gym", start: at("2026-11-19 21:00"), end: at("2026-11-19 22:00"),
                                         isAllDay: false, status: .blocked, ref: ref))
        let snapshot = WidgetSnapshot(madeAt: at("2026-11-19 14:05"), items: items)

        let data = try JSONEncoder().encode(snapshot)
        let back = try JSONDecoder().decode(WidgetSnapshot.self, from: data)
        XCTAssertEqual(back, snapshot)
        XCTAssertEqual(back.items.last?.ref, ref)
    }

    func testLinksComeBackTheSame() {
        let ref = EventRef(calendarID: "A1:B2", eventID: "C1:abc123@google.com",
                           occurrenceStart: Date(timeIntervalSinceReferenceDate: 785_250_000.123))

        XCTAssertEqual(WidgetLink.destination(of: WidgetLink.url(.event(ref))), .event(ref))
        XCTAssertEqual(WidgetLink.destination(of: WidgetLink.url(.newPlan)), .newPlan)
        XCTAssertEqual(WidgetLink.destination(of: WidgetLink.url(.myDay)), .myDay)
        XCTAssertNil(WidgetLink.destination(of: URL(string: "https://example.com/new")!))
    }
}
