import XCTest
@testable import SyncCore

/// A work calendar that comes back to the device is still being fetched:
/// no new blocks through it for a while, or every plan would get two.
final class DeviceReturnTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.return.tests.\(UUID().uuidString)") ?? .standard
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testNewBlocksWaitAfterTheCalendarComesBack() {
        DeviceReturn.note(onlyThroughAccount: true, targetID: nil, defaults: defaults, now: start)
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: start)
        XCTAssertTrue(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start.addingTimeInterval(60)))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults,
                                               now: start.addingTimeInterval(DeviceReturn.settleTime)))
    }

    func testARestartDoesNotStartTheWaitAgain() {
        DeviceReturn.note(onlyThroughAccount: true, targetID: nil, defaults: defaults, now: start)
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: start)
        let later = start.addingTimeInterval(DeviceReturn.settleTime + 1)
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: later)
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: later))
    }

    func testAUsualDeviceNeverWaits() {
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: start)
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))
    }

    func testTheWaitOutlivesATimeWithoutAnyCalendar() {
        DeviceReturn.note(onlyThroughAccount: true, targetID: nil, defaults: defaults, now: start)
        DeviceReturn.note(onlyThroughAccount: false, targetID: nil, defaults: defaults, now: start)
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: start)
        XCTAssertTrue(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))
    }
}
