import XCTest
@testable import HoldsUI

final class SettingsTextTests: XCTestCase {
    func testRemoveRowSaysWhatMattersNow() {
        XCTAssertEqual(SettingsText.removeNote(message: nil, hasWorkCalendar: true), "Your own events stay.")
        XCTAssertEqual(SettingsText.removeNote(message: nil, hasWorkCalendar: false), "Choose a work calendar first.")
        XCTAssertEqual(SettingsText.removeNote(message: "Removed 2 blocks.", hasWorkCalendar: false), "Removed 2 blocks.")
    }

    func testRemoveWarningNamesTheCalendarAndOtherDevices() {
        let text = SettingsText.removeWarning(from: "Work")
        XCTAssertTrue(text.contains("in Work,") && text.contains("your other devices"))
    }

    func testRemindersNoteForEachDevice() {
        XCTAssertEqual(SettingsText.remindersNote(blocked: false, on: "Mac"),
                       SettingsText.remindersNote(blocked: false, on: "iPhone"))
        XCTAssertTrue(SettingsText.remindersNote(blocked: true, on: "Mac").contains("System Settings"))
        XCTAssertTrue(SettingsText.remindersNote(blocked: true, on: "iPhone").contains("Full Access"))
    }

    func testNotifyNotePromisesLessOnIPhone() {
        XCTAssertEqual(SettingsText.notifyNote(refused: false, on: "Mac"), "At the times set in your Google Calendar.")
        XCTAssertTrue(SettingsText.notifyNote(refused: false, on: "iPhone").contains("can arrive late"))
        XCTAssertTrue(SettingsText.notifyNote(refused: true, on: "Mac").contains("on this Mac"))
    }

    /// Before the yes nothing is written, and the words must not claim it is.
    func testNoClaimAboutBlocksBeforeTheYes() {
        XCTAssertFalse(WorkAccountText.waiting.contains("adds your blocks"))
        XCTAssertFalse(WorkAccountText.waiting.contains("puts your blocks"))
    }
}
