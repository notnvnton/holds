import XCTest
@testable import SyncCore

final class NewPlanDefaultTests: XCTestCase {
    private typealias Item = NewPlanSources.Item

    private let family = Item(key: "k-family", calendarID: "id-family")
    private let home = Item(key: "k-home", calendarID: "id-home")
    private let travel = Item(key: "k-travel", calendarID: "id-travel")

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func saved(_ key: String, at seconds: TimeInterval = 1_000) -> NewPlanChoice {
        NewPlanChoice(key: key, device: "Mac", savedAt: at(seconds))
    }

    private func sources(_ here: [NewPlanSources.Item], elsewhere: Set<String> = []) -> NewPlanSources {
        NewPlanSources(here: here, known: Set(here.map(\.key)).union(elsewhere), elsewhere: elsewhere)
    }

    // MARK: Where a plan goes

    /// The bug this replaces: the first calendar of the list was taken.
    func testSeveralCalendarsAndNoAnswerAsks() {
        XCTAssertEqual(NewPlanDefault().place(in: sources([family, home])), .ask)
    }

    func testSharedChoiceWinsWhateverTheOrder() {
        let choice = NewPlanDefault(shared: saved("k-travel"))
        XCTAssertEqual(choice.place(in: sources([family, home, travel])), .calendar(travel))
        XCTAssertEqual(choice.place(in: sources([travel, home, family])), .calendar(travel))
    }

    func testOneCalendarNeedsNoAnswer() {
        XCTAssertEqual(NewPlanDefault().place(in: sources([home])), .calendar(home))
        XCTAssertFalse(NewPlanDefault().showsInSettings(sources([home])))
    }

    func testNoWritableCalendar() {
        XCTAssertEqual(NewPlanDefault(shared: saved("k-home")).place(in: sources([], elsewhere: ["k-home"])), .noCalendar)
    }

    /// One calendar here, others on another device: which one is meant is not known.
    func testOneCalendarHereAndMoreElsewhereAsks() {
        let here = sources([home], elsewhere: ["k-travel"])
        XCTAssertEqual(NewPlanDefault().place(in: here), .ask)
        XCTAssertTrue(NewPlanDefault().showsInSettings(here))
    }

    func testMissingSharedCalendarNeverFallsBack() {
        let choice = NewPlanDefault(shared: saved("k-home"))
        let here = sources([travel], elsewhere: ["k-home"])
        XCTAssertEqual(choice.place(in: here), .ask)
        XCTAssertEqual(choice.missingKey(in: here), "k-home")
        XCTAssertTrue(choice.showsInSettings(here))
    }

    /// The shared calendar is here but takes no changes.
    func testReadOnlySharedCalendarAsks() {
        let choice = NewPlanDefault(shared: saved("k-home"))
        let here = NewPlanSources(here: [travel], known: ["k-home", "k-travel"])
        XCTAssertEqual(choice.place(in: here), .ask)
    }

    func testChoiceForARemovedSourceCountsAsNone() {
        let choice = NewPlanDefault(shared: saved("k-gone"))
        XCTAssertEqual(choice.place(in: sources([family, home])), .ask)
        XCTAssertNil(choice.missingKey(in: sources([family, home])))
    }

    // MARK: Answers

    func testFirstAnswerIsForAllDevices() {
        var choice = NewPlanDefault()
        let here = sources([family, home])
        XCTAssertTrue(choice.choose("k-home", in: here, device: "iPhone", now: at(2_000)))
        XCTAssertEqual(choice.shared, NewPlanChoice(key: "k-home", device: "iPhone", savedAt: at(2_000)))
        XCTAssertNil(choice.hereKey)
        XCTAssertEqual(choice.place(in: here), .calendar(home))
    }

    func testAnswerWhileTheSharedOneIsMissingStaysHere() {
        var choice = NewPlanDefault(shared: saved("k-home"))
        let here = sources([family, travel], elsewhere: ["k-home"])
        XCTAssertFalse(choice.choose("k-travel", in: here, device: "iPhone", now: at(2_000)))
        XCTAssertEqual(choice.shared, saved("k-home"))
        XCTAssertEqual(choice.place(in: here), .calendar(travel))
        XCTAssertEqual(choice.missingKey(in: here), "k-home")
    }

    func testSharedCalendarComesBackAndLeadsAgain() {
        let choice = NewPlanDefault(shared: saved("k-home"), hereKey: "k-travel")
        XCTAssertEqual(choice.place(in: sources([home, travel])), .calendar(home))
    }

    func testAnUnknownCalendarIsNotTaken() {
        var choice = NewPlanDefault()
        XCTAssertFalse(choice.choose("k-gone", in: sources([family, home]), device: "Mac"))
        XCTAssertEqual(choice, NewPlanDefault())
    }

    func testALaterAnswerWinsOverAClockThatRunsAhead() {
        var choice = NewPlanDefault(shared: saved("k-home", at: 9_000))
        choice.choose("k-family", in: sources([family, home]), device: "Mac", now: at(2_000))
        XCTAssertEqual(choice.shared?.savedAt, at(9_001))
    }

    // MARK: Ticking and unticking

    func testSecondCalendarKeepsTheFirstAsDefault() {
        var choice = NewPlanDefault()
        XCTAssertTrue(choice.keepOnlyOne(in: sources([travel]), device: "Mac", now: at(2_000)))
        XCTAssertEqual(choice.place(in: sources([family, travel])), .calendar(travel))
    }

    func testKeepOnlyOneLeavesAChoiceAndAnOpenQuestionAlone() {
        var chosen = NewPlanDefault(shared: saved("k-home"))
        XCTAssertFalse(chosen.keepOnlyOne(in: sources([home]), device: "Mac"))
        XCTAssertEqual(chosen.shared, saved("k-home"))
        var open = NewPlanDefault()
        XCTAssertFalse(open.keepOnlyOne(in: sources([family, home]), device: "Mac"))
        XCTAssertNil(open.shared)
    }

    func testUntickingTheDefaultAsks() {
        let choice = NewPlanDefault(shared: saved("k-home"))
        XCTAssertEqual(choice.askBeforeRemoving("k-home", in: sources([family, home, travel])), [family, travel])
    }

    func testUntickingAnotherCalendarOrTheLastButOneDoesNotAsk() {
        let choice = NewPlanDefault(shared: saved("k-home"))
        XCTAssertNil(choice.askBeforeRemoving("k-family", in: sources([family, home, travel])))
        XCTAssertNil(choice.askBeforeRemoving("k-home", in: sources([home, travel])))
        XCTAssertEqual(choice.place(in: sources([travel])), .calendar(travel))
        XCTAssertNil(choice.askBeforeRemoving("k-home", in: sources([home])))
    }

    func testUntickingWithOneLeftHereAndMoreElsewhereAsks() {
        let choice = NewPlanDefault(shared: saved("k-home"))
        XCTAssertEqual(choice.askBeforeRemoving("k-home", in: sources([home, travel], elsewhere: ["k-family"])), [travel])
    }

    func testAnswerAfterUntickingReplacesTheDefault() {
        var choice = NewPlanDefault(shared: saved("k-home"))
        XCTAssertTrue(choice.choose("k-travel", in: sources([family, travel]), device: "Mac", now: at(2_000)))
        XCTAssertEqual(choice.place(in: sources([family, travel])), .calendar(travel))
    }

    /// Unticking this device's own answer changes only this device.
    func testUntickingTheAnswerOfThisDevice() {
        var choice = NewPlanDefault(shared: saved("k-home"), hereKey: "k-travel")
        XCTAssertEqual(choice.askBeforeRemoving("k-travel", in: sources([family, travel], elsewhere: ["k-home"])), [family])
        XCTAssertFalse(choice.choose("k-family", in: sources([family], elsewhere: ["k-home"]), device: "Mac"))
        XCTAssertEqual(choice.shared, saved("k-home"))
        XCTAssertEqual(choice.hereKey, "k-family")
    }

    // MARK: From the source book

    func testSourcesFromTheBook() {
        let book = SourceBook(entries: [
            SourceEntry(key: "k-home", title: "Home"),
            SourceEntry(key: "k-travel", title: "Travel"),
            SourceEntry(key: "k-feed", title: "Holidays"),
            SourceEntry(key: "k-mac", title: "Only on the Mac"),
        ])
        let states: [String: SourceState] = [
            "k-home": .linked("id-home"), "k-travel": .linked("id-travel"),
            "k-feed": .linked("id-feed"), "k-mac": .notHere,
        ]
        let result = NewPlanSources(book: book, states: states, writable: ["id-other", "id-travel", "id-home"])
        XCTAssertEqual(result.here, [travel, home])
        XCTAssertEqual(result.known, ["k-home", "k-travel", "k-feed", "k-mac"])
        XCTAssertEqual(result.elsewhere, ["k-mac"])
    }

    // MARK: iCloud

    func testRoundTrip() throws {
        let original = saved("k-home")
        let data = try XCTUnwrap(original.encoded())
        XCTAssertEqual(NewPlanChoice.decoded(data), original)
        XCTAssertLessThan(data.count, 200)
    }

    func testTheLaterChoiceWins() {
        let old = saved("k-home", at: 1_000)
        let new = saved("k-travel", at: 2_000)
        XCTAssertEqual(NewPlanChoice.sync(remote: nil, local: nil), .nothing)
        XCTAssertEqual(NewPlanChoice.sync(remote: nil, local: old), .publish)
        XCTAssertEqual(NewPlanChoice.sync(remote: old, local: nil), .take(old))
        XCTAssertEqual(NewPlanChoice.sync(remote: new, local: old), .take(new))
        XCTAssertEqual(NewPlanChoice.sync(remote: old, local: new), .publish)
        XCTAssertEqual(NewPlanChoice.sync(remote: old, local: old), .nothing)
    }

    func testAChoiceForARemovedSourceIsNotSent() {
        let stale = NewPlanDefault(shared: saved("k-gone", at: 9_000))
        let here = sources([family, home])
        XCTAssertEqual(stale.sync(with: saved("k-home"), in: here), .take(saved("k-home")))
        XCTAssertEqual(stale.sync(with: nil, in: here), .nothing)
        XCTAssertEqual(NewPlanDefault(shared: saved("k-home")).sync(with: nil, in: here), .publish)
    }

    // MARK: Words

    func testTheQuestionSaysWhyItIsAsked() {
        let items = [family, travel]
        let first = NewPlanQuestion(reason: .first, items: items)
        let missing = NewPlanQuestion(reason: .missing("Home"), items: items)
        let off = NewPlanQuestion(reason: .turningOff("Home"), items: items)
        XCTAssertFalse(first.body(on: "Mac").contains("Home"))
        XCTAssertTrue(missing.body(on: "Mac").contains("Home isn’t on this Mac"))
        XCTAssertTrue(off.footnote.contains("Cancel keeps Home on"))
        XCTAssertEqual(Set([first.id, missing.id, off.id]).count, 3)
    }

    func testSettingsNoteForEachState() {
        XCTAssertTrue(NewPlanText.note(chosen: nil, missing: nil, on: "iPhone").contains("asks once"))
        XCTAssertTrue(NewPlanText.note(chosen: "Home", missing: nil, on: "iPhone").contains("another calendar in any plan"))
        let away = NewPlanText.note(chosen: "Travel", missing: "Home", on: "iPhone")
        XCTAssertTrue(away.contains("Home isn’t on this iPhone") && away.contains("Travel"))
        XCTAssertTrue(NewPlanText.note(chosen: nil, missing: "Home", on: "Mac").contains("Choose a calendar"))
    }

    /// The setup in iCloud keeps its own place: an older version writes it
    /// back whole and must not be able to wipe the choice.
    func testTheChoiceHasItsOwnPlace() {
        XCTAssertNotEqual(NewPlanChoice.storeKey, SharedSetup.storeKey)
    }
}
