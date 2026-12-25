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

    /// Before the yes nothing is written, and the words must not claim it is.
    func testNoClaimAboutBlocksBeforeTheYes() {
        XCTAssertFalse(WorkAccountText.waiting.contains("adds your blocks"))
        XCTAssertFalse(WorkAccountText.waiting.contains("puts your blocks"))
    }
}
