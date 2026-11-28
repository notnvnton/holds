import XCTest
@testable import HoldsUI
import SyncCore

/// Build 6G: the summary on "Use your Mac setup?", as in mockup S6iPhone.
final class SetupTextTests: XCTestCase {
    private let setup = SharedSetup(
        sources: [SourceEntry(key: "a", title: "Home"), SourceEntry(key: "b", title: "Family"), SourceEntry(key: "c", title: "Travel")],
        removedKeys: [], targetTitle: "Work", targetAccount: "Google", blockTitle: "Busy 🔒", device: "Mac"
    )

    func testSummaryAsInTheMockup() {
        let rows = SetupText.rows(setup)
        XCTAssertEqual(rows.map { $0.title }, ["Blocks go to", "Plans from", "Block name", "Skips", "Week starts"])
        XCTAssertEqual(rows.map { $0.value }, ["Work · Google", "Home, Family, Travel", "Busy 🔒", "All-day, free, declined", "System"])
    }

    func testSkipsLine() {
        var some = setup
        some.skipAllDay = false
        some.skipDeclined = false
        XCTAssertEqual(SetupText.skips(some), "Free")
        some.skipFree = false
        XCTAssertEqual(SetupText.skips(some), "Nothing")
    }

    func testTextsNameTheOtherDevice() {
        XCTAssertEqual(SetupText.heading(from: "iPhone"), "Use your iPhone setup?")
        XCTAssertEqual(SetupText.body(from: "iPhone"), "Holds is already set up on your iPhone. Copy the same settings here in one tap.")
        XCTAssertEqual(SetupText.useButton(from: "Mac"), "Use Mac setup")
    }
}
