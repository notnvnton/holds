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
}
