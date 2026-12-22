import XCTest
@testable import SyncCore

/// Build 6K: the copy of the setup the widget reads the day by.
final class WidgetSetupTests: XCTestCase {

    private let setup = WidgetSetup(
        sourceIDs: ["cal-home", "cal-family"], keys: ["cal-home": "key-home", "cal-family": "key-family"],
        visibleKeys: ["key-home", "key-family"], targetID: "cal-work", blockTitle: "Busy 🔒",
        skipAllDay: true, skipFree: false, skipDeclined: true, showReminders: true)

    func testSettingsAreTheAppsOwn() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let end = start.addingTimeInterval(2 * 86_400)
        let settings = setup.settings(from: start, to: end)
        XCTAssertEqual(settings.blockTitle, "Busy 🔒")
        XCTAssertEqual(settings.visibleSourceIDs, ["key-home", "key-family"])
        XCTAssertEqual(settings.windowStart, start)
        XCTAssertEqual(settings.windowEnd, end)
        XCTAssertTrue(settings.skipAllDay)
        XCTAssertFalse(settings.skipFree)
        XCTAssertTrue(settings.skipDeclined)
    }

    /// The widget ticks a reminder off by its id; snapshots from before 6K
    /// still read, without one.
    func testRemindersCarryTheirID() throws {
        let due = Date(timeIntervalSinceReferenceDate: 3_600)
        let snapshot = WidgetSnapshot(madeAt: due, dayItems: [],
                                      reminders: [ReminderItem(id: "r-1", title: "Filters", due: due, listTitle: "Home")])
        XCTAssertEqual(snapshot.items.first?.reminderID, "r-1")
        let old = #"{"title":"Sport","start":0,"end":3600,"isAllDay":false,"status":"blocked"}"#
        let item = try JSONDecoder().decode(WidgetSnapshot.Item.self, from: Data(old.utf8))
        XCTAssertNil(item.reminderID)
    }

    /// The setup an older Holds left names a work calendar; a device without
    /// one leaves it out.
    func testReadsAnOldSetupAndOneWithoutAWorkCalendar() throws {
        let old = #"{"sourceIDs":["a"],"keys":{"a":"k"},"visibleKeys":["k"],"targetID":"cal-work","blockTitle":"Busy","skipAllDay":true,"skipFree":true,"skipDeclined":true,"showReminders":false}"#
        XCTAssertEqual(try JSONDecoder().decode(WidgetSetup.self, from: Data(old.utf8)).targetID, "cal-work")
        var alone = setup
        alone.targetID = nil
        let data = try JSONEncoder().encode(alone)
        XCTAssertNil(try JSONDecoder().decode(WidgetSetup.self, from: data).targetID)
    }

    func testSurvivesTheAppGroupRoundTrip() throws {
        let data = try JSONEncoder().encode(setup)
        XCTAssertEqual(try JSONDecoder().decode(WidgetSetup.self, from: data), setup)
    }
}
