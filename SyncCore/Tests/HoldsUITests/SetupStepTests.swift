import SyncCore
import XCTest
@testable import HoldsUI

final class SetupStepTests: XCTestCase {
    private func next(waits: Bool = false, counted: Bool = true, blocking: Bool = true, only: Bool = true,
                      notifies: Bool = false, offered: Bool = false) -> SetupStep? {
        SetupStep.next(blocksWait: waits, isCounted: counted, isBlocking: blocking, worksOnlyInGoogle: only,
                       notifies: notifies, wasOffered: offered)
    }

    func testBlocksFirst() {
        XCTAssertEqual(next(waits: true), .addBlocks)
        XCTAssertEqual(next(waits: true, only: false), .addBlocks)
        XCTAssertNil(next(waits: true, counted: false), "no number before the work calendar was read")
    }

    func testNotificationsOnceAndOnlyWhereNothingElseNotifies() {
        XCTAssertEqual(next(), .notifications)
        XCTAssertNil(next(blocking: false), "one thing at a time: the blocks are not in yet")
        XCTAssertNil(next(only: false), "Calendar notifies there")
        XCTAssertNil(next(notifies: true))
        XCTAssertNil(next(offered: true))
    }

    func testTheWordsNameTheButton() {
        XCTAssertEqual(SetupStep.addBlocks.button(plans: 2), "Add 2 Blocks")
        XCTAssertEqual(SetupStep.waitingHint(plans: 2), "Holds isn’t blocking yet. Press Add 2 Blocks.")
        XCTAssertEqual(SetupStep.waitingHint(plans: 0), "Holds isn’t blocking yet. Press Start Blocking.")
        XCTAssertTrue(SetupStep.addBlocks.text(plans: 1, on: "Mac").hasPrefix("Add the block and"))
        XCTAssertFalse(SetupStep.addBlocks.text(plans: 0, on: "Mac").contains("Add"))
        XCTAssertTrue(SetupStep.notifications.text(plans: 0, on: "iPhone").contains("this iPhone"))
    }
}
