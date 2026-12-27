import XCTest
@testable import SyncCore

final class MeetingAlertsTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func meeting(_ id: String, inMinutes: Double, remind: [Int], title: String = "Sync", declined: Bool = false)
        -> MeetingAlerts.Meeting {
        let start = now.addingTimeInterval(inMinutes * 60)
        return MeetingAlerts.Meeting(id: "google:\(id)|1", eventID: id, title: title, start: start,
                                     end: start.addingTimeInterval(1800), minutes: remind, isDeclined: declined)
    }

    private func plan(_ meetings: [MeetingAlerts.Meeting], answers: [String: MyAnswer] = [:]) -> [MeetingAlert] {
        MeetingAlerts.plan(meetings, answers: answers, now: now) { _, _ in "time" }
    }

    func testEachReminderOnceAndOnlyAhead() {
        let alerts = plan([meeting("a", inMinutes: 20, remind: [30, 10, 10, 0])])
        XCTAssertEqual(alerts.map(\.fireAt), [now.addingTimeInterval(600), now.addingTimeInterval(1200)])
        XCTAssertEqual(Set(alerts.map(\.id)).count, 2)
        XCTAssertTrue(plan([meeting("a", inMinutes: 20, remind: [])]).isEmpty)
        XCTAssertTrue(plan([meeting("a", inMinutes: 10, remind: [10])]).isEmpty, "its moment is now")
    }

    func testTheNearestSixtyFour() {
        let many = (1...100).reversed().map { meeting("m\($0)", inMinutes: Double($0) * 60, remind: [10, 5]) }
        let alerts = plan(many)
        XCTAssertEqual(alerts.count, 64)
        XCTAssertEqual(alerts.first?.eventID, "m1")
        XCTAssertEqual(alerts.last?.eventID, "m32", "two reminders of a meeting take two places")
    }

    func testDeclinedHereOrAtGoogle() {
        let going = meeting("a", inMinutes: 60, remind: [10])
        let declined = meeting("b", inMinutes: 60, remind: [10], declined: true)
        XCTAssertEqual(plan([going, declined]).map(\.eventID), ["a"])
        XCTAssertEqual(plan([going, declined], answers: [going.id: .notGoing, declined.id: .going]).map(\.eventID), ["b"])
    }

    func testAMeetingWithoutATitle() {
        XCTAssertEqual(plan([meeting("a", inMinutes: 60, remind: [10], title: "")]).first?.title, "(No title)")
    }

    func testOnlyWhatChangedIsWritten() {
        let before = plan([meeting("a", inMinutes: 60, remind: [10]), meeting("b", inMinutes: 90, remind: [10]),
                           meeting("c", inMinutes: 120, remind: [10])])
        XCTAssertEqual(MeetingAlerts.changes(waiting: before, wanted: before), .init(remove: [], add: []))
        let after = plan([meeting("a", inMinutes: 60, remind: [10]), meeting("b", inMinutes: 100, remind: [10])])
        let changes = MeetingAlerts.changes(waiting: before, wanted: after)
        XCTAssertEqual(changes.remove, [before[2].id])
        XCTAssertEqual(changes.add.map(\.id), [before[1].id], "a moved meeting takes its old place")
        XCTAssertEqual(MeetingAlerts.changes(waiting: before, wanted: []).remove.count, 3)
    }
}
