import XCTest
@testable import SyncCore

/// Build 6V.2: blocks of a source the person removed go at once, on any
/// device, without the mass-delete brake (found in the 6V check: unticking
/// the only calendar left its blocks in place).
final class RemovedSourceTests: XCTestCase {

    private func settings(visible: Set<String> = [], removed: Set<String>) -> SyncSettings {
        var settings = makeSettings(visible: visible)
        settings.removedSourceIDs = removed
        return settings
    }

    func testManyBlocksOfARemovedSourceGoWithoutTheBrake() {
        let blocks = (1...8).map { day in
            block("b\(day)", "2026-11-\(19 + day) 15:00", "2026-11-\(19 + day) 16:00", source: "old", nonce: "n\(day)")
        }
        let plan = makePlan([], blocks, settings: settings(removed: ["old"]))
        XCTAssertNil(plan.heldBack)
        XCTAssertEqual(Set(plan.deleteIDs), Set(blocks.map(\.id)))
        XCTAssertEqual(Set(plan.immediateDeleteIDs), Set(blocks.map(\.id)))
        XCTAssertTrue(plan.pendingDeleteIDs.isEmpty)
    }

    func testRemovedBlockIsReplacedByTheNewSource() {
        // The calendar was unticked and ticked again: it has a new key now.
        let plan = makePlan(
            [personal("Sport", "2026-11-29 13:00", "2026-11-29 15:00", source: "new")],
            [block("b1", "2026-11-29 13:00", "2026-11-29 15:00", source: "old")],
            settings: settings(visible: ["new", "old"], removed: ["old"])
        )
        XCTAssertEqual(plan.deleteIDs, ["b1"])
        XCTAssertEqual(plan.create.count, 1)
        XCTAssertEqual(Marker(notes: plan.create.first?.notes)?.sourceID, "new")
    }

    func testOtherBlocksStillFollowTheUsualRules() {
        let plan = makePlan(
            [],
            [block("b-old", "2026-11-20 15:00", "2026-11-20 16:00", source: "old"),
             block("b-other", "2026-11-21 15:00", "2026-11-21 16:00", source: "iphone-key")],
            settings: settings(visible: [], removed: ["old"])
        )
        // The other device's block is not visible here and stays.
        XCTAssertEqual(plan.deleteIDs, ["b-old"])
    }
}
