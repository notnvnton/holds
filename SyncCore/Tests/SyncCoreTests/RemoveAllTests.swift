import XCTest
@testable import SyncCore

/// Remove all blocks: every marked event goes, from any device and any
/// personal calendar; events without the marker always stay.
final class RemoveAllTests: XCTestCase {

    func testRemovesBlocksFromEverySource() {
        let target = [
            block("mac", "2026-11-19 15:00", "2026-11-19 16:00", source: "home", nonce: "a1"),
            block("phone", "2026-11-20 15:00", "2026-11-20 16:00", source: "other-device-id", nonce: "b2"),
            meeting("m1", "Standup", "2026-11-19 10:00", "2026-11-19 10:15"),
        ]
        let plan = SyncPlanner.removeAll(target: target)

        XCTAssertEqual(plan.deleteIDs, ["mac", "phone"])
        XCTAssertEqual(plan.immediateDeleteIDs, ["mac", "phone"])
        XCTAssertTrue(plan.create.isEmpty)
        XCTAssertTrue(plan.renameIDs.isEmpty)
    }

    func testKeepsEverythingWithoutTheMarker() {
        let target = [
            meeting("m1", "Standup", "2026-11-19 10:00", "2026-11-19 10:15"),
            // Same title as a block, but no marker: someone else's event.
            meeting("m2", "Busy 🔒", "2026-11-19 15:00", "2026-11-19 16:00"),
        ]
        XCTAssertTrue(SyncPlanner.removeAll(target: target).isEmpty)
    }

    func testFindsTheMarkerAmongServerText() {
        let target = [
            block("b1", "2026-11-19 15:00", "2026-11-19 16:00", extraNotes: "\n-- Sent from FastMail"),
        ]
        XCTAssertEqual(SyncPlanner.removeAll(target: target).deleteIDs, ["b1"])
    }

    func testNothingToRemove() {
        XCTAssertTrue(SyncPlanner.removeAll(target: []).isEmpty)
    }
}
