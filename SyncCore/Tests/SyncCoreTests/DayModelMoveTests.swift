import XCTest
@testable import SyncCore

final class DayModelMoveTests: XCTestCase {

    func testMoveInfoReachesTheDayView() {
        let info = MoveInfo(
            eventID: "e1", calendarID: "home",
            occurrenceStart: at("2026-11-19 15:00"), occurrenceEnd: at("2026-11-19 16:00"),
            isRecurring: true)
        let source = SourceEvent(
            sourceID: "home", interval: slot("2026-11-19 15:00", "2026-11-19 16:00"),
            title: "Dentist", move: info)
        let items = DayModel.items(
            sources: [source], target: [meeting("m1", "Planning", "2026-11-19 10:00", "2026-11-19 11:00")],
            settings: makeSettings(),
            from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"))

        XCTAssertEqual(items.first { $0.title == "Dentist" }?.move, info)
        XCTAssertNil(items.first { $0.title == "Planning" }?.move)
    }

    func testPlanWithoutMoveInfoCannotBeMoved() {
        let source = SourceEvent(
            sourceID: "home", interval: slot("2026-11-19 15:00", "2026-11-19 16:00"), title: "Dinner with Ana")
        let items = DayModel.items(
            sources: [source], target: [], settings: makeSettings(),
            from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"))

        XCTAssertNil(items.first?.move)
    }

    /// A plan with guests cannot be moved, but it can still be opened.
    func testPlanThatCannotMoveCanStillBeOpened() {
        let ref = EventRef(calendarID: "home", eventID: "e2", occurrenceStart: at("2026-11-19 15:00"))
        let source = SourceEvent(
            sourceID: "home", interval: slot("2026-11-19 15:00", "2026-11-19 16:00"),
            title: "Dinner with Ana", ref: ref)
        let items = DayModel.items(
            sources: [source], target: [], settings: makeSettings(),
            from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"))

        XCTAssertNil(items.first?.move)
        XCTAssertEqual(items.first?.ref, ref)
    }

    func testWorkMeetingCanBeOpened() {
        let ref = EventRef(calendarID: "work", eventID: "m1", occurrenceStart: at("2026-11-19 10:00"))
        let meeting = TargetEvent(
            id: "m1|0", interval: slot("2026-11-19 10:00", "2026-11-19 11:00"), title: "Planning", ref: ref)
        let items = DayModel.items(
            sources: [], target: [meeting], settings: makeSettings(),
            from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"))

        XCTAssertEqual(items.first?.ref, ref)
    }

    /// Without its own ref, a movable plan is opened from its move info.
    func testMovablePlanGetsItsRefFromMoveInfo() {
        let info = MoveInfo(
            eventID: "e1", calendarID: "home",
            occurrenceStart: at("2026-11-19 15:00"), occurrenceEnd: at("2026-11-19 16:00"),
            isRecurring: false)
        let item = DayItem(kind: .personal(.blocked), title: "Dentist",
                           interval: slot("2026-11-19 15:00", "2026-11-19 16:00"), isAllDay: false, move: info)

        XCTAssertEqual(item.ref, EventRef(calendarID: "home", eventID: "e1", occurrenceStart: at("2026-11-19 15:00")))
    }
}
