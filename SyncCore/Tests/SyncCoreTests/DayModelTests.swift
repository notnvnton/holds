import XCTest
@testable import SyncCore

final class DayModelTests: XCTestCase {

    private func day(_ sources: [SourceEvent], _ target: [TargetEvent]) -> [DayItem] {
        DayModel.items(
            sources: sources,
            target: target,
            settings: makeSettings(),
            from: at("2026-11-19 00:00"),
            to: at("2026-11-20 00:00")
        )
    }

    func testPlanWithItsBlockIsShownOnce() {
        let items = day(
            [personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")],
            [block("b1", "2026-11-19 15:00", "2026-11-19 16:00")]
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "Dentist")
        XCTAssertEqual(items.first?.kind, .personal(.blocked))
    }

    func testABlockTheAccountAlreadyHasShowsAsBlocked() {
        let lunch = slot("2026-11-19 12:00", "2026-11-19 13:00")
        let items = DayModel.items(
            sources: [personal("Lunch", "2026-11-19 12:00", "2026-11-19 13:00")], target: [],
            settings: makeSettings(), from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"),
            extraBlocks: [lunch])
        XCTAssertEqual(items.map(\.kind), [.personal(.blocked)])
    }

    func testPlanWithoutBlockIsPending() {
        let items = day([personal("Bouldering", "2026-11-19 19:00", "2026-11-19 21:00")], [])

        XCTAssertEqual(items.first?.kind, .personal(.pending))
    }

    /// Without a work calendar no plan waits for a block, and leftovers of an
    /// old read of work are not shown.
    func testWithoutAWorkCalendarPlansAreJustPlans() {
        let items = DayModel.items(
            sources: [personal("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", allDay: true),
                      personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")],
            target: [meeting("m1", "Weekly sync", "2026-11-19 10:30", "2026-11-19 11:00"),
                     block("b1", "2026-11-19 15:00", "2026-11-19 16:00")],
            settings: makeSettings(), from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"),
            extraBlocks: [slot("2026-11-19 15:00", "2026-11-19 16:00")], hasWorkCalendar: false)

        XCTAssertEqual(items.map(\.title), ["Holiday", "Dentist"])
        XCTAssertEqual(items.map(\.kind), [.personal(.plain), .personal(.plain)])
    }

    func testSkippedPlanIsMarkedNotBlocked() {
        let items = day([personal("Holiday", "2026-11-19 00:00", "2026-11-20 00:00", allDay: true)], [])

        XCTAssertEqual(items.first?.kind, .personal(.notBlocked))
    }

    func testWorkMeetingKeepsItsCalendarID() {
        let items = day([], [meeting("m1", "Weekly sync", "2026-11-19 10:30", "2026-11-19 11:00")])

        // Lets the big window open the meeting in Apple Calendar.
        XCTAssertEqual(items.first?.eventID, "m1")
    }

    func testWorkMeetingsShareTheListInTimeOrder() {
        let items = day(
            [personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")],
            [
                meeting("m2", "Campaign review", "2026-11-19 17:00", "2026-11-19 18:00"),
                meeting("m1", "Weekly sync", "2026-11-19 10:30", "2026-11-19 11:00"),
                block("b1", "2026-11-19 15:00", "2026-11-19 16:00"),
            ]
        )

        XCTAssertEqual(items.map { $0.title }, ["Weekly sync", "Dentist", "Campaign review"])
        XCTAssertEqual(items.map { $0.kind }, [.work, .personal(.blocked), .work])
    }

    func testPlaceholderFromAnotherToolIsFoldedIn() {
        // A block written by another tool: same title, same slot, no Holds marker.
        let items = day(
            [personal("Sport", "2026-11-19 12:30", "2026-11-19 14:30")],
            [meeting("n8n", "Busy 🔒", "2026-11-19 12:30", "2026-11-19 14:30")]
        )

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.kind, .personal(.blocked))
    }

    func testEventsFromOtherDaysAreLeftOut() {
        let items = day(
            [personal("Tomorrow", "2026-11-20 10:00", "2026-11-20 11:00")],
            [meeting("m1", "Yesterday", "2026-11-18 10:00", "2026-11-18 11:00")]
        )

        XCTAssertTrue(items.isEmpty)
    }
}
