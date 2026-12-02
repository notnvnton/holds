import XCTest
@testable import SyncCore

/// Build 1.0.1 (6S): which blocks still need the silent alarm.
final class BlockAlarmTests: XCTestCase {
    func testNoAlarmIsLeftAlone() {
        // Review 2026-12-02, 1: only a reminder the device can see counts.
        XCTAssertFalse(BlockAlarm.needsSilencing([]))
    }

    func testAnAlarmBeforeTheStartRings() {
        XCTAssertTrue(BlockAlarm.needsSilencing([BlockAlarm.Seen(absoluteDate: nil)]))
    }

    func testAnAlarmOnARealDateRings() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(BlockAlarm.needsSilencing([BlockAlarm.Seen(absoluteDate: date)]))
    }

    func testTheSilentAlarmIsLeftAlone() {
        XCTAssertFalse(BlockAlarm.needsSilencing([BlockAlarm.Seen(absoluteDate: BlockAlarm.silentDate)]))
    }

    func testSilentPlusARealOneStillRings() {
        XCTAssertTrue(BlockAlarm.needsSilencing([BlockAlarm.Seen(absoluteDate: BlockAlarm.silentDate),
                                                 BlockAlarm.Seen(absoluteDate: nil)]))
    }
}
