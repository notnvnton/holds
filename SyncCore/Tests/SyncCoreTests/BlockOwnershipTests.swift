import XCTest
@testable import SyncCore

/// Build 6R (audit 2026-11-30): a marker copied into a meeting does not make
/// the meeting a block.
final class BlockOwnershipTests: XCTestCase {

    private let notes = "Placed by Holds\nholds:v1:A1BDDC6E:be365e49"

    func testASingleEventWithoutGuestsIsABlock() {
        XCTAssertEqual(Marker.ofBlock(notes: notes, hasAttendees: false, isRecurring: false),
                       Marker(sourceID: "A1BDDC6E", nonce: "be365e49"))
    }

    func testAMeetingWithGuestsIsNever() {
        XCTAssertNil(Marker.ofBlock(notes: notes, hasAttendees: true, isRecurring: false))
    }

    func testARepeatingEventIsNever() {
        XCTAssertNil(Marker.ofBlock(notes: notes, hasAttendees: false, isRecurring: true))
    }

    func testTextAddedAfterTheMarkerKeepsIt() {
        // A meeting tool in the work account adds its own paragraph under it.
        let added = notes + "\n\n---\nWe are using AI tools to help process this meeting."
        XCTAssertEqual(Marker.ofBlock(notes: added, hasAttendees: false, isRecurring: false)?.nonce, "be365e49")
    }

    /// The planner never touches an event whose notes the bridge left out:
    /// it only fills a slot, as a real meeting does.
    func testACopiedMarkerLeftOutIsAForeignEvent() {
        let start = Date(timeIntervalSinceReferenceDate: 820_000_000)
        let meeting = TargetEvent(id: "meeting", interval: Interval(start: start, end: start.addingTimeInterval(3600)),
                                  title: "Review", notes: nil)
        let settings = SyncSettings(blockTitle: "Busy 🔒", visibleSourceIDs: ["A1BDDC6E"],
                                    windowStart: start.addingTimeInterval(-86_400),
                                    windowEnd: start.addingTimeInterval(86_400))
        let plan = SyncPlanner.plan(sources: [], target: [meeting], settings: settings)
        XCTAssertTrue(plan.deleteIDs.isEmpty)
        XCTAssertTrue(plan.renameIDs.isEmpty)
    }
}
