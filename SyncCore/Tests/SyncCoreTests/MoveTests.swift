import XCTest
@testable import SyncCore

/// Which removals may happen at once and which wait for a second read.
final class MoveTests: XCTestCase {

    func testMovedPlanRemovesItsOldBlockAtOnce() {
        let sources = [personal("Test", "2026-11-17 07:45", "2026-11-17 08:45")]
        let target = [block("old", "2026-11-17 07:15", "2026-11-17 08:15")]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.create.map(\.interval), [slot("2026-11-17 07:45", "2026-11-17 08:45")])
        XCTAssertEqual(plan.deleteIDs, ["old"])
        XCTAssertEqual(plan.immediateDeleteIDs, ["old"])
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testPlainDeletionWaits() {
        let target = [block("old", "2026-11-17 07:15", "2026-11-17 08:15")]
        let plan = makePlan([], target)

        XCTAssertEqual(plan.deleteIDs, ["old"])
        XCTAssertTrue(plan.immediateDeleteIDs.isEmpty)
        XCTAssertEqual(plan.pendingDeleteIDs, ["old"])
    }

    func testThreeMovesAllHappenAtOnce() {
        let sources = [
            personal("A", "2026-11-17 10:00", "2026-11-17 11:00"),
            personal("B", "2026-11-18 10:00", "2026-11-18 11:00"),
            personal("C", "2026-11-19 10:00", "2026-11-19 11:00"),
        ]
        let target = [
            block("a", "2026-11-17 09:00", "2026-11-17 10:00"),
            block("b", "2026-11-18 09:00", "2026-11-18 10:00"),
            block("c", "2026-11-19 09:00", "2026-11-19 10:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.create.count, 3)
        XCTAssertEqual(Set(plan.immediateDeleteIDs), ["a", "b", "c"])
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testOneMovePlusOneCancellationLeavesOneWaiting() {
        // A moved from 09:00 to 10:00 on the 17th; the plan on the 20th was cancelled.
        let sources = [personal("A", "2026-11-17 10:00", "2026-11-17 11:00")]
        let target = [
            block("moved", "2026-11-17 09:00", "2026-11-17 10:00"),
            block("cancelled", "2026-11-20 09:00", "2026-11-20 10:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.immediateDeleteIDs, ["moved"])
        XCTAssertEqual(plan.pendingDeleteIDs, ["cancelled"])
    }

    func testHalfLoadedReadWithOneNewEventRemovesAtMostOneBlock() {
        // The calendar came back with only one event, and it is new.
        let sources = [personal("New", "2026-11-21 10:00", "2026-11-21 11:00")]
        let target = [
            block("b1", "2026-11-17 10:00", "2026-11-17 11:00"),
            block("b2", "2026-11-18 10:00", "2026-11-18 11:00"),
            block("b3", "2026-11-19 10:00", "2026-11-19 11:00"),
            block("b4", "2026-11-20 10:00", "2026-11-20 11:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.immediateDeleteIDs.count, 1)
        XCTAssertEqual(plan.pendingDeleteIDs.count, 3)
    }

    func testNewEventInAnotherCalendarDoesNotPayForThisOne() {
        let settings = makeSettings(visible: ["home", "gym"])
        let sources = [personal("Climbing", "2026-11-17 18:00", "2026-11-17 19:00", source: "gym")]
        let target = [block("old", "2026-11-17 07:15", "2026-11-17 08:15", source: "home")]
        let plan = makePlan(sources, target, settings: settings)

        XCTAssertTrue(plan.immediateDeleteIDs.isEmpty)
        XCTAssertEqual(plan.pendingDeleteIDs, ["old"])
    }

    func testDuplicateIsRemovedAtOnce() {
        let sources = [personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00")]
        let target = [
            block("keep", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "aa"),
            block("dup", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "bb"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.immediateDeleteIDs, ["dup"])
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testBlockUnderARealMeetingIsRemovedAtOnce() {
        let sources = [personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00")]
        let target = [
            block("ours", "2026-11-17 14:00", "2026-11-17 16:00"),
            meeting("m1", "Planning", "2026-11-17 14:00", "2026-11-17 16:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.immediateDeleteIDs, ["ours"])
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testHeldBackMassDeleteStaysHeldEvenWithNewEvents() {
        let sources = [personal("New", "2026-11-30 10:00", "2026-11-30 11:00")]
        let target = (1...6).map { day in
            block("b\(day)", "2026-12-0\(day) 10:00", "2026-12-0\(day) 11:00")
        }
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.heldBack, .massDelete(count: 6))
        XCTAssertTrue(plan.deleteIDs.isEmpty)
        XCTAssertTrue(plan.immediateDeleteIDs.isEmpty)
    }

    func testPairsWithTheClosestOldBlock() {
        let sources = [personal("A", "2026-11-18 10:30", "2026-11-18 11:30")]
        let target = [
            block("far", "2026-11-25 10:00", "2026-11-25 11:00"),
            block("near", "2026-11-18 10:00", "2026-11-18 11:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.immediateDeleteIDs, ["near"])
        XCTAssertEqual(plan.pendingDeleteIDs, ["far"])
    }

    func testSecondReadKeepsItsOwnMoves() {
        let target = [
            block("old", "2026-11-17 07:15", "2026-11-17 08:15"),
            block("gone", "2026-11-20 09:00", "2026-11-20 10:00"),
        ]
        // First read: nothing moved yet, the 20th looks cancelled.
        let first = makePlan([personal("Test", "2026-11-17 07:15", "2026-11-17 08:15")], target)
        // Second read: the 20th really is gone, and Test was moved meanwhile.
        let second = makePlan([personal("Test", "2026-11-17 07:45", "2026-11-17 08:45")], target)

        let confirmed = second.confirmingDeletes(from: first)
        XCTAssertEqual(Set(confirmed.deleteIDs), ["old", "gone"])
    }
}

final class SeriesMoveTests: XCTestCase {

    func testMovingAWholeSeriesIsNotHeldBack() {
        // A daily plan moved from 09:00 to 10:00 for ten days at once.
        let days = (17...26)
        let sources = days.map { day in
            personal("Run", "2026-11-\(day) 10:00", "2026-11-\(day) 11:00")
        }
        let target = days.map { day in
            block("b\(day)", "2026-11-\(day) 09:00", "2026-11-\(day) 10:00")
        }
        let plan = makePlan(sources, target)

        XCTAssertNil(plan.heldBack)
        XCTAssertEqual(plan.create.count, 10)
        XCTAssertEqual(plan.deleteIDs.count, 10)
        XCTAssertEqual(plan.immediateDeleteIDs.count, 10)
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testEmptyCalendarIsStillHeldBack() {
        let target = (17...26).map { day in
            block("b\(day)", "2026-11-\(day) 09:00", "2026-11-\(day) 10:00")
        }
        let plan = makePlan([], target)

        XCTAssertEqual(plan.heldBack, .massDelete(count: 10))
        XCTAssertTrue(plan.deleteIDs.isEmpty)
    }
}
