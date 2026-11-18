import XCTest
@testable import SyncCore

/// iPhone in the background: a plain deletion is confirmed by the next pass,
/// not by a second read 20 seconds later. Deletions are remembered by the
/// marker code, because event ids may change between launches.
final class NextPassConfirmTests: XCTestCase {

    private let target = [
        block("b17", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "n17"),
        block("b24", "2026-11-24 14:00", "2026-11-24 16:00", nonce: "n24"),
    ]
    private let sport17 = personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00")
    private let sport24 = personal("Sport", "2026-11-24 14:00", "2026-11-24 16:00")

    func testDeletionWaitsForTheNextPass() {
        let first = makePlan([sport17], target)
        XCTAssertEqual(first.deleteIDs, ["b24"])

        XCTAssertTrue(first.confirmingDeletes(seenBefore: []).deleteIDs.isEmpty)
        let waiting = first.waitingNonces(seenBefore: [])
        XCTAssertEqual(waiting, ["n24"])

        let second = makePlan([sport17], target)
        XCTAssertEqual(second.confirmingDeletes(seenBefore: waiting).deleteIDs, ["b24"])
        XCTAssertTrue(second.waitingNonces(seenBefore: waiting).isEmpty)
    }

    func testCalendarBackInTheNextPassDeletesNothing() {
        // First pass: the calendar came back empty for a moment.
        let first = makePlan([], target)
        let waiting = first.waitingNonces(seenBefore: [])
        XCTAssertEqual(waiting, ["n17", "n24"])
        XCTAssertTrue(first.confirmingDeletes(seenBefore: []).deleteIDs.isEmpty)

        // Next pass: everything is back.
        let second = makePlan([sport17, sport24], target)
        XCTAssertTrue(second.confirmingDeletes(seenBefore: waiting).deleteIDs.isEmpty)
        XCTAssertTrue(second.waitingNonces(seenBefore: waiting).isEmpty)
    }

    func testNewEventIdBetweenPassesStillConfirms() {
        let first = makePlan([sport17], target)
        let waiting = first.waitingNonces(seenBefore: [])

        // After a sync the server gave the same block a new event id.
        let resynced = [
            block("b17", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "n17"),
            block("b24-new", "2026-11-24 14:00", "2026-11-24 16:00", nonce: "n24"),
        ]
        let second = makePlan([sport17], resynced)
        XCTAssertEqual(second.confirmingDeletes(seenBefore: waiting).deleteIDs, ["b24-new"])
    }

    func testDuplicateGoesAtOnce() {
        let doubled = [
            block("keep", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "aa"),
            block("dup", "2026-11-17 14:00", "2026-11-17 16:00", nonce: "zz"),
        ]
        let plan = makePlan([sport17], doubled)

        XCTAssertEqual(plan.confirmingDeletes(seenBefore: []).deleteIDs, ["dup"])
        XCTAssertTrue(plan.waitingNonces(seenBefore: []).isEmpty)
    }

    func testMovedPlanGoesAtOnce() {
        let old = [block("old", "2026-11-19 07:15", "2026-11-19 08:15", nonce: "o1")]
        let moved = personal("Run", "2026-11-19 07:45", "2026-11-19 08:45")
        let plan = makePlan([moved], old)

        XCTAssertEqual(plan.create.count, 1)
        XCTAssertEqual(plan.confirmingDeletes(seenBefore: []).deleteIDs, ["old"])
        XCTAssertTrue(plan.waitingNonces(seenBefore: []).isEmpty)
    }

    func testHeldBackMassDeleteRemembersNothing() {
        let many = (0..<6).map { day in
            block("b\(day)", "2026-11-2\(day) 10:00", "2026-11-2\(day) 11:00", nonce: "m\(day)")
        }
        let plan = makePlan([], many)

        XCTAssertEqual(plan.heldBack, .massDelete(count: 6))
        XCTAssertTrue(plan.deleteNonces.isEmpty)
        XCTAssertTrue(plan.waitingNonces(seenBefore: []).isEmpty)
    }

    func testEveryDeletionHasItsCode() {
        let plan = makePlan([], target)
        XCTAssertEqual(Set(plan.deleteNonceByID.keys), Set(plan.deleteIDs))
        XCTAssertEqual(plan.deleteNonces, ["n17", "n24"])
    }
}
