import XCTest
@testable import SyncCore

/// The account hears about a cancelled meeting before the device does: a
/// block for that slot waits instead of appearing and going again.
final class FlickerGuardTests: XCTestCase {

    private let lunch = ["2026-11-19 12:00", "2026-11-19 13:00"]
    private let sport = ["2026-11-19 18:00", "2026-11-19 19:00"]

    private func plan(_ sources: [SourceEvent], _ target: [TargetEvent]) -> SyncPlan {
        makePlan(sources, target)
    }

    func testFirstReadHoldsNothing() {
        var guard_ = FlickerGuard()
        let sources = [personal("Lunch", lunch[0], lunch[1])]
        let (kept, held) = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:00"))
        XCTAssertEqual(held, 0)
        XCTAssertEqual(kept.create.count, 1)
    }

    func testBlockWaitsWhenTheMeetingThereWasJustCancelled() {
        var guard_ = FlickerGuard()
        let sources = [personal("Lunch with team", lunch[0], lunch[1]), personal("Sport", sport[0], sport[1])]
        let withMeeting = [meeting("m1", "Team lunch", lunch[0], lunch[1])]

        // The meeting holds the slot: no block for lunch, one for sport.
        let first = guard_.filter(plan(sources, withMeeting), target: withMeeting, now: at("2026-11-19 09:00"))
        XCTAssertEqual(first.plan.create.map(\.interval), [slot(sport[0], sport[1])])
        XCTAssertEqual(first.held, 0)

        // Google drops the meeting; the copy is still on the device.
        let second = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:01"))
        XCTAssertEqual(second.held, 1)
        XCTAssertEqual(second.plan.create.map(\.interval), [slot(sport[0], sport[1])], "other blocks go at once")

        // Still within ten minutes: still held.
        let third = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:10"))
        XCTAssertEqual(third.held, 1)

        // Past ten minutes and the plan is still there: the block goes in.
        let fourth = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:12"))
        XCTAssertEqual(fourth.held, 0)
        XCTAssertEqual(fourth.plan.create.count, 2)
    }

    func testTheMeetingComingBackEndsTheWait() {
        var guard_ = FlickerGuard()
        let sources = [personal("Lunch", lunch[0], lunch[1])]
        let withMeeting = [meeting("m1", "Team lunch", lunch[0], lunch[1])]
        _ = guard_.filter(plan(sources, withMeeting), target: withMeeting, now: at("2026-11-19 09:00"))
        _ = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:01"))
        let back = guard_.filter(plan(sources, withMeeting), target: withMeeting, now: at("2026-11-19 09:02"))
        XCTAssertEqual(back.held, 0)
        XCTAssertTrue(back.plan.create.isEmpty, "the meeting holds the slot again")
        // Gone again later: a new wait starts from then.
        let again = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:30"))
        XCTAssertEqual(again.held, 1)
    }

    func testOwnBlocksAndAllDayEventsAreNotMeetings() {
        var guard_ = FlickerGuard()
        let sources = [personal("Lunch", lunch[0], lunch[1])]
        let ours = [block("b1", lunch[0], lunch[1])]
        _ = guard_.filter(plan(sources, ours), target: ours, now: at("2026-11-19 09:00"))
        // Our own block going away is not a cancelled meeting.
        let next = guard_.filter(plan(sources, []), target: [], now: at("2026-11-19 09:01"))
        XCTAssertEqual(next.held, 0)
        XCTAssertEqual(next.plan.create.count, 1)
    }
}
