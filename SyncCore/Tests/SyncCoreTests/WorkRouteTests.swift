import XCTest
@testable import SyncCore

/// A device without the work calendar must never fall back to its own
/// calendars: against an empty target every plan would get a block again.
final class WorkRouteTests: XCTestCase {
    private let slot = Interval(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3600))

    func testWithoutADeviceCalendarThereIsNoDeviceRoute() {
        let answers: [RemoteRead?] = [nil, .useDevice, .skip(reason: "Google didn't answer")]
        for answer in answers {
            guard case .noPass = WorkRoute.decide(onlyThroughAccount: true, answer: answer) else {
                return XCTFail("expected no pass")
            }
        }
    }

    func testWithADeviceCalendarNothingChanges() {
        guard case .device = WorkRoute.decide(onlyThroughAccount: false, answer: .useDevice),
              case .device = WorkRoute.decide(onlyThroughAccount: false, answer: nil),
              case .noPass = WorkRoute.decide(onlyThroughAccount: false, answer: .skip(reason: "x"))
        else { return XCTFail("the device route changed") }
    }

    func testTheAccountsCalendarIsPlannedAgainst() {
        let event = TargetEvent(id: "m", interval: slot, title: "Meeting")
        guard case .account(let events) = WorkRoute.decide(onlyThroughAccount: true, answer: .target([event])) else {
            return XCTFail("expected the account")
        }
        XCTAssertEqual(events.map(\.id), ["m"])
    }

    func testMeetingsAndBlocksOutliveTheShortLimitOnlyWhenAsked() {
        let readAt = Date(timeIntervalSince1970: 0)
        let block = TargetEvent(id: "b", interval: slot, title: "Busy", notes: Marker(sourceID: "home", nonce: "n1").notes)
        let read = WorkMeetings.Read(start: readAt, end: readAt.addingTimeInterval(86_400), readAt: readAt, events: [block])
        let hourLater = readAt.addingTimeInterval(3600)
        XCTAssertTrue(WorkMeetings.merge(device: [], google: read, now: hourLater).isEmpty)
        XCTAssertEqual(WorkMeetings.merge(device: [], google: read, now: hourLater, maxAge: WorkMeetings.aloneMaxAge).count, 1)
        XCTAssertEqual(WorkMeetings.blockIntervals(read, now: hourLater), [slot])
        XCTAssertTrue(WorkMeetings.blockIntervals(read, now: readAt.addingTimeInterval(25 * 3600)).isEmpty)
    }
}
