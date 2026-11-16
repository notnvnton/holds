import XCTest
@testable import SyncCore

final class ConfirmTests: XCTestCase {

    private let target = [
        block("b17", "2026-11-17 14:00", "2026-11-17 16:00"),
        block("b24", "2026-11-24 14:00", "2026-11-24 16:00"),
    ]

    func testDeleteGoesAheadWhenBothReadsAgree() {
        let sources = [personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00")]
        let first = makePlan(sources, target)
        let second = makePlan(sources, target)

        XCTAssertEqual(second.confirmingDeletes(from: first).deleteIDs, ["b24"])
        XCTAssertEqual(second.unconfirmedDeletes(from: first), 0)
    }

    func testHalfLoadedFirstReadDeletesNothing() {
        // First read: the calendar came back empty for a moment.
        let first = makePlan([], target)
        // Second read: everything is back.
        let second = makePlan([
            personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00"),
            personal("Sport", "2026-11-24 14:00", "2026-11-24 16:00"),
        ], target)

        XCTAssertEqual(first.deleteIDs.count, 2)
        XCTAssertTrue(second.confirmingDeletes(from: first).deleteIDs.isEmpty)
    }

    func testHalfLoadedSecondReadDeletesNothing() {
        let sources = [
            personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00"),
            personal("Sport", "2026-11-24 14:00", "2026-11-24 16:00"),
        ]
        let first = makePlan(sources, target)
        let second = makePlan([], target)

        XCTAssertTrue(second.confirmingDeletes(from: first).deleteIDs.isEmpty)
        XCTAssertEqual(second.unconfirmedDeletes(from: first), 2)
    }

    func testCreatesAndRenamesComeFromTheSecondRead() {
        let first = makePlan([], target)
        let second = makePlan([
            personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00"),
            personal("Sport", "2026-11-24 14:00", "2026-11-24 16:00"),
            personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00"),
        ], target)

        let confirmed = second.confirmingDeletes(from: first)
        XCTAssertEqual(confirmed.create.map(\.interval), [slot("2026-11-19 15:00", "2026-11-19 16:00")])
        XCTAssertTrue(confirmed.deleteIDs.isEmpty)
    }
}
