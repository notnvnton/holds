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

    // Build D4, mockup S6hCloudStatus: what "In sync" says.

    private var berlin: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    func testCloudDetailNamesTheOtherDevice() {
        let now = Date(timeIntervalSince1970: 1_795_886_000)
        let change = now.addingTimeInterval(-7_200)
        let text = SetupText.cloudDetail(here: "Mac", lastChange: change, by: "iPhone", now: now, calendar: berlin)
        XCTAssertEqual(text, "Your Holds settings are saved in iCloud and match this Mac. Last change: today at \(ClockText.time(change)), on iPhone.")
    }

    func testCloudDetailOnThisDeviceAndYesterday() {
        let now = Date(timeIntervalSince1970: 1_795_886_000)
        let change = now.addingTimeInterval(-86_400)
        let text = SetupText.cloudDetail(here: "iPhone", lastChange: change, by: "iPhone", now: now, calendar: berlin)
        XCTAssertEqual(text, "Your Holds settings are saved in iCloud and match this iPhone. Last change: yesterday at \(ClockText.time(change)), on this iPhone.")
        XCTAssertEqual(SetupText.cloudDetail(here: "Mac", lastChange: nil, by: nil),
                       "Your Holds settings are saved in iCloud and match this Mac.")
    }

    func testCloudOffNote() {
        XCTAssertEqual(SetupText.cloudOffNote(here: "Mac"),
                       "This Mac isn't signed in to iCloud, so Holds keeps its settings only here. Sign in to iCloud and they match your iPhone again.")
        XCTAssertEqual(SetupText.cloudOffNote(here: "iPhone"),
                       "This iPhone isn't signed in to iCloud, so Holds keeps its settings only here. Sign in to iCloud in Settings and they match your Mac again.")
    }
}
