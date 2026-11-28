import XCTest
@testable import SyncCore

/// Build 6G: the setup that travels through iCloud, and what each device does with it.
final class SharedSetupTests: XCTestCase {

    private func setup(device: String = "Mac", at seconds: TimeInterval = 1_000,
                       sources: [SourceEntry] = [SourceEntry(key: "k-home", title: "Home", addedOn: "Mac")],
                       removed: [String] = [], target: String? = "Holds Test", title: String = "Busy 🔒") -> SharedSetup {
        SharedSetup(sources: sources, removedKeys: removed, targetTitle: target, targetAccount: "Google",
                    blockTitle: title, device: device, savedAt: Date(timeIntervalSince1970: seconds))
    }

    private func local(joined: Bool = false, setUp: Bool = false, fresh: Bool = false,
                       stamp: TimeInterval? = nil, device: String = "iPhone") -> SetupSync.Local {
        SetupSync.Local(joined: joined, isSetUp: setUp, startedFresh: fresh,
                        lastStamp: stamp.map { Date(timeIntervalSince1970: $0) }, device: device)
    }

    // MARK: The value in iCloud

    func testRoundTrip() throws {
        let original = setup()
        let data = try XCTUnwrap(original.encoded())
        XCTAssertEqual(SharedSetup.decoded(data), original)
    }

    /// The plan said about 1 KB. Three sources, two removed: well under that.
    func testTypicalSetupIsSmall() throws {
        let typical = setup(sources: [
            SourceEntry(key: "a1b2c3d4e5f6", title: "Home", addedOn: "Mac"),
            SourceEntry(key: "b1b2c3d4e5f6", title: "Family", addedOn: "Mac"),
            SourceEntry(key: "c1b2c3d4e5f6", title: "Travel", addedOn: "iPhone"),
        ], removed: ["d1b2c3d4e5f6", "e1b2c3d4e5f6"])
        let data = try XCTUnwrap(typical.encoded())
        XCTAssertLessThan(data.count, 1024)
    }

    /// Fifty sources with long names and the full list of removed keys stay
    /// far below the 1 MB that one iCloud key-value value may hold.
    func testLargestSetupFitsEasily() throws {
        let sources = (0..<50).map { SourceEntry(key: String(format: "%012d", $0), title: String(repeating: "x", count: 60), addedOn: "Mac") }
        let removed = (0..<SourceBook.removedLimit).map { String(format: "r%011d", $0) }
        let data = try XCTUnwrap(setup(sources: sources, removed: removed).encoded())
        XCTAssertLessThan(data.count, 16 * 1024)
    }

    func testSameSettingsIgnoresWhoAndWhen() {
        var other = setup(device: "iPhone", at: 5_000)
        other.targetAccount = "name@gmail.com"
        XCTAssertTrue(setup().sameSettings(as: other))
        other.blockTitle = "Away"
        XCTAssertFalse(setup().sameSettings(as: other))
    }

    // MARK: Removals win

    func testLocalRemovalDropsTheSource() {
        let remote = setup(sources: [SourceEntry(key: "k-home", title: "Home"), SourceEntry(key: "k-travel", title: "Travel")],
                           removed: ["k-old"])
        let merged = remote.keepingRemovals(["k-travel"])
        XCTAssertEqual(merged.sources.map(\.key), ["k-home"])
        XCTAssertEqual(merged.removedKeys, ["k-old", "k-travel"])
    }

    func testRemovalsStayWithinTheLimit() {
        let remote = setup(removed: (0..<SourceBook.removedLimit).map { "r\($0)" })
        let merged = remote.keepingRemovals(["new"])
        XCTAssertEqual(merged.removedKeys.count, SourceBook.removedLimit)
        XCTAssertEqual(merged.removedKeys.last, "new")
    }

    // MARK: Finding the work calendar

    func testTargetKeepsTheCurrentCalendarWithTheName() {
        let calendars = [LocalCalendar(id: "a", title: "Holds Test"), LocalCalendar(id: "b", title: "Holds Test")]
        XCTAssertEqual(SharedSetup.targetID(for: "Holds Test", calendars: calendars, current: "b"), "b")
    }

    func testTargetTakesTheOnlyCalendarWithTheName() {
        let calendars = [LocalCalendar(id: "a", title: "Home"), LocalCalendar(id: "b", title: "holds test ")]
        XCTAssertEqual(SharedSetup.targetID(for: "Holds Test", calendars: calendars, current: "a"), "b")
    }

    func testTargetWithTwoOrNoneIsLeftToThePerson() {
        let two = [LocalCalendar(id: "a", title: "Work"), LocalCalendar(id: "b", title: "Work")]
        XCTAssertNil(SharedSetup.targetID(for: "Work", calendars: two, current: nil))
        XCTAssertNil(SharedSetup.targetID(for: "Work", calendars: [LocalCalendar(id: "c", title: "Home")], current: "c"))
        XCTAssertNil(SharedSetup.targetID(for: nil, calendars: two, current: "a"))
    }

    // MARK: What a device does

    func testFirstDevicePublishes() {
        XCTAssertEqual(SetupSync.decide(remote: nil, current: setup(), local: local(setUp: true)), .publish)
        XCTAssertEqual(SetupSync.decide(remote: nil, current: setup(), local: local(setUp: false)), .nothing)
    }

    func testSecondDeviceIsOffered() {
        let remote = setup()
        XCTAssertEqual(SetupSync.decide(remote: remote, current: setup(target: nil), local: local()), .offer(remote))
    }

    func testStartFreshIsNotOfferedAgain() {
        XCTAssertEqual(SetupSync.decide(remote: setup(), current: setup(target: nil), local: local(fresh: true)), .nothing)
        XCTAssertEqual(SetupSync.decide(remote: setup(), current: setup(target: "Work"),
                                        local: local(setUp: true, fresh: true)), .publish)
    }

    /// Mac and iPhone set up apart before 6G: neither overwrites the other,
    /// the person is asked.
    func testTwoOldSetupsAsk() {
        let remote = setup(device: "Mac")
        XCTAssertEqual(SetupSync.decide(remote: remote, current: setup(device: "iPhone", target: "Holds Test iPhone"),
                                        local: local(setUp: true)), .offer(remote))
        XCTAssertEqual(SetupSync.decide(remote: setup(device: "Mac", at: 7), current: setup(device: "iPhone"),
                                        local: local(setUp: true)), .join(Date(timeIntervalSince1970: 7)))
    }

    func testJoinedDeviceTakesANewerSetup() {
        let remote = setup(at: 2_000, title: "Away")
        XCTAssertEqual(SetupSync.decide(remote: remote, current: setup(), local: local(joined: true, setUp: true, stamp: 1_000)),
                       .apply(remote))
    }

    func testJoinedDeviceWithTheSameSettingsOnlyNotesTheStamp() {
        let remote = setup(at: 2_000)
        XCTAssertEqual(SetupSync.decide(remote: remote, current: setup(), local: local(joined: true, setUp: true, stamp: 1_000)),
                       .join(Date(timeIntervalSince1970: 2_000)))
        XCTAssertEqual(SetupSync.decide(remote: remote, current: setup(), local: local(joined: true, setUp: true, stamp: 2_000)),
                       .nothing)
    }

    func testJoinedDeviceWithANewerChangeSendsIt() {
        XCTAssertEqual(SetupSync.decide(remote: setup(at: 1_000), current: setup(title: "Away"),
                                        local: local(joined: true, setUp: true, stamp: 3_000)), .publish)
    }

    /// iCloud still holds what this device last took: the difference is a
    /// change made here, and it must go out, not be undone.
    func testOwnChangeAfterTheLastSyncGoesOut() {
        XCTAssertEqual(SetupSync.decide(remote: setup(at: 1_000), current: setup(title: "Away"),
                                        local: local(joined: true, setUp: true, stamp: 1_000.0004)), .publish)
    }

    // MARK: Names that differ on purpose

    func testPickingWhereTheSharedNameIsMissingStaysHere() {
        let here = [LocalCalendar(id: "a", title: "Arbeit Test")]
        let result = SharedSetup.picking("Arbeit Test", shared: "Holds Test", calendars: here)
        XCTAssertEqual(result.shared, "Holds Test")
        XCTAssertTrue(result.picked)
    }

    func testPickingAnotherCalendarChangesItEverywhere() {
        let here = [LocalCalendar(id: "a", title: "Holds Test"), LocalCalendar(id: "b", title: "Work")]
        let result = SharedSetup.picking("Work", shared: "Holds Test", calendars: here)
        XCTAssertEqual(result.shared, "Work")
        XCTAssertFalse(result.picked)
    }

    func testPickedCalendarStaysWhenTheSharedNameIsMissing() {
        let here = [LocalCalendar(id: "a", title: "Arbeit Test")]
        XCTAssertEqual(SharedSetup.targetID(for: "Holds Test", calendars: here, current: "a", currentIsPicked: true), "a")
        XCTAssertNil(SharedSetup.targetID(for: "Holds Test", calendars: here, current: "a", currentIsPicked: false))
    }

    func testRenameTravelsOnlyFromTheSharedName() {
        XCTAssertEqual(SharedSetup.renamedTarget(seen: "Holds Test", now: "Holds Probe", shared: "Holds Test", picked: false), "Holds Probe")
        XCTAssertNil(SharedSetup.renamedTarget(seen: "Arbeit", now: "Arbeit 2", shared: "Holds Test", picked: true))
        XCTAssertNil(SharedSetup.renamedTarget(seen: "Holds Test", now: "Holds Test", shared: "Holds Test", picked: false))
        XCTAssertEqual(SharedSetup.renamedTarget(seen: nil, now: "Holds Test", shared: nil, picked: false), "Holds Test")
    }

    func testSourceTitleChangesOnlyOnItsOwnDevice() {
        var book = SourceBook(entries: [SourceEntry(key: "k", title: "Travel", addedOn: "Mac")], links: ["k": "cal-r"])
        let calendars = [LocalCalendar(id: "cal-r", title: "Reisen")]
        let states = book.states(calendars: calendars, targetID: nil)
        XCTAssertFalse(book.adopt(states, calendars: calendars, device: "iPhone"))
        XCTAssertEqual(book.entries[0].title, "Travel")
        XCTAssertTrue(book.adopt(states, calendars: calendars, device: "Mac"))
        XCTAssertEqual(book.entries[0].title, "Reisen")
    }

    // MARK: Sources from iCloud

    func testTakeKeepsLinksOfSourcesStillThere() {
        var book = SourceBook(entries: [SourceEntry(key: "k-home", title: "Home"), SourceEntry(key: "k-gone", title: "Gone")],
                              links: ["k-home": "cal-home", "k-gone": "cal-gone"])
        book.take(setup(sources: [SourceEntry(key: "k-home", title: "Home"), SourceEntry(key: "k-new", title: "New")],
                        removed: ["k-gone"]))
        XCTAssertEqual(book.entries.map(\.key), ["k-home", "k-new"])
        XCTAssertEqual(book.removedKeys, ["k-gone"])
        XCTAssertEqual(book.links, ["k-home": "cal-home"])
    }
}
