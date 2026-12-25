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

    private func read(_ chosenID: String?, here: Bool, any: Bool = true, at now: Date) -> Bool {
        DeviceReturn.cameBack(chosenID: chosenID, isHere: here, anyCalendars: any, defaults: defaults, now: now)
    }

    func testACalendarGoneAndBackWaitsOnce() {
        XCTAssertFalse(read("work", here: true, at: start))
        XCTAssertFalse(read("work", here: false, at: start))
        XCTAssertFalse(read("work", here: false, at: start))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))

        let back = start.addingTimeInterval(3_600)
        XCTAssertTrue(read("work", here: true, at: back))
        XCTAssertTrue(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: back))
        XCTAssertFalse(read("work", here: true, at: back.addingTimeInterval(60)))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults,
                                               now: back.addingTimeInterval(DeviceReturn.settleTime)))
    }

    /// A locked iPhone reads no calendars at all: that is no return.
    func testNoCalendarsAtAllSaysNothing() {
        XCTAssertFalse(read("work", here: false, any: false, at: start))
        XCTAssertFalse(read("work", here: true, at: start))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))
    }

    func testAnotherChoiceIsNoReturn() {
        XCTAssertFalse(read("work", here: false, at: start))
        XCTAssertFalse(read("other", here: true, at: start))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "other", defaults: defaults, now: start))
        XCTAssertFalse(read("work", here: false, at: start))
        XCTAssertFalse(read(nil, here: false, at: start))
        XCTAssertFalse(read("work", here: true, at: start))
    }

    func testTheWaitOutlivesATimeWithoutAnyCalendar() {
        DeviceReturn.note(onlyThroughAccount: true, targetID: nil, defaults: defaults, now: start)
        DeviceReturn.note(onlyThroughAccount: false, targetID: nil, defaults: defaults, now: start)
        DeviceReturn.note(onlyThroughAccount: false, targetID: "work", defaults: defaults, now: start)
        XCTAssertTrue(DeviceReturn.isSettling(targetID: "work", defaults: defaults, now: start))
    }
}
