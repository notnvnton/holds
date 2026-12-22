import XCTest
@testable import SyncCore

/// The work calendar comes back under a new id: Holds takes it again only
/// when there is no doubt which one it is.
final class WorkCalendarMarkTests: XCTestCase {
    private let mark = WorkCalendarMark(id: "old", title: "Work", account: "name@example.com")

    private func calendar(_ id: String, title: String = "Work", account: String = "name@example.com",
                          writable: Bool = true) -> WorkCalendarMark.Candidate {
        .init(id: id, title: title, account: account, isWritable: writable)
    }

    func testTakesTheSameCalendarUnderItsNewID() {
        XCTAssertEqual(mark.returned(chosenID: "old", calendars: [calendar("new"), calendar("home", title: "Home")],
                                     personal: ["home"]), "new")
    }

    func testStaysWhileTheChosenOneIsHere() {
        XCTAssertNil(mark.returned(chosenID: "old", calendars: [calendar("old"), calendar("new")], personal: []))
    }

    func testANamesakeElsewhereNeverTakesOver() {
        XCTAssertNil(mark.returned(chosenID: "old", calendars: [calendar("x", account: "iCloud")], personal: []))
        XCTAssertNil(mark.returned(chosenID: "old", calendars: [calendar("x")], personal: ["x"]))
        XCTAssertNil(mark.returned(chosenID: "old", calendars: [calendar("x", writable: false)], personal: []))
    }

    func testTwoOfThemOrNoChoiceIsForThePerson() {
        XCTAssertNil(mark.returned(chosenID: "old", calendars: [calendar("a"), calendar("b")], personal: []))
        XCTAssertNil(mark.returned(chosenID: nil, calendars: [calendar("a")], personal: []))
        XCTAssertNil(mark.returned(chosenID: "other", calendars: [calendar("a")], personal: []),
                     "the mark is of another calendar than the one chosen")
    }

    func testNewBlocksWaitWhileItIsFetched() {
        let defaults = UserDefaults(suiteName: "holds.mark.tests.\(UUID().uuidString)") ?? .standard
        let now = Date(timeIntervalSince1970: 1_000_000)
        DeviceReturn.markReturned(targetID: "new", defaults: defaults, now: now)
        XCTAssertTrue(DeviceReturn.isSettling(targetID: "new", defaults: defaults, now: now.addingTimeInterval(60)))
        XCTAssertFalse(DeviceReturn.isSettling(targetID: "old", defaults: defaults, now: now))
    }
}
