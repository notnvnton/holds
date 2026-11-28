import XCTest
@testable import SyncCore

/// Build 6V: sources keep one key on every device, are found by name, and a
/// device leaves alone the blocks of a source it has no calendar for.
final class SourceBookTests: XCTestCase {

    private let home = LocalCalendar(id: "cal-home", title: "Home")
    private let googleHome = LocalCalendar(id: "cal-ghome", title: "Home")
    private let family = LocalCalendar(id: "cal-family", title: "Family")
    private let work = LocalCalendar(id: "cal-work", title: "Work")

    // MARK: Moving over from older builds

    func testMigrationKeepsCalendarIDsAsKeys() {
        let book = SourceBook.migrated(from: ["cal-home", "cal-family"], calendars: [home, family, work],
                                       targetID: "cal-work", device: "Mac")
        XCTAssertEqual(book.entries.map(\.key), ["cal-family", "cal-home"])
        XCTAssertEqual(book.entries.map(\.title), ["Family", "Home"])
        XCTAssertEqual(book.entries.first?.addedOn, "Mac")
        XCTAssertEqual(book.links, ["cal-home": "cal-home", "cal-family": "cal-family"])
        let states = book.states(calendars: [home, family, work], targetID: "cal-work")
        // Same keys as before, so the blocks in the work calendar keep their marker.
        XCTAssertEqual(book.keysByCalendar(states), ["cal-home": "cal-home", "cal-family": "cal-family"])
    }

    func testMigrationLeavesOutTheTarget() {
        let book = SourceBook.migrated(from: ["cal-home", "cal-work"], calendars: [home, work],
                                       targetID: "cal-work", device: "iPhone")
        XCTAssertEqual(book.entries.map(\.key), ["cal-home"])
    }

    // MARK: Finding sources

    func testStoredLinkWinsOverTheName() {
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home")], links: ["k1": "cal-ghome"])
        let states = book.states(calendars: [home, googleHome], targetID: nil)
        XCTAssertEqual(states["k1"], .linked("cal-ghome"))
    }

    func testOneCalendarWithTheNameLinksByItself() {
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: " home ", addedOn: "Mac")])
        let states = book.states(calendars: [home, family], targetID: nil)
        XCTAssertEqual(states["k1"], .linked("cal-home"))
    }

    func testTwoCalendarsWithTheNameAsk() {
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home", addedOn: "Mac")])
        let states = book.states(calendars: [home, googleHome], targetID: nil)
        XCTAssertEqual(states["k1"], .choose(["cal-ghome", "cal-home"]))
    }

    func testNoCalendarWithTheNameIsNotHere() {
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: "Travel", addedOn: "Mac")])
        XCTAssertEqual(book.states(calendars: [home], targetID: nil)["k1"], .notHere)
    }

    func testNoneOfTheseStaysNotHere() {
        var book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home")])
        book.markNotHere("k1")
        XCTAssertEqual(book.states(calendars: [home], targetID: nil)["k1"], .notHere)
    }

    func testMissingCalendarIsNotSwappedForAnotherWithTheSameName() {
        // Home from iCloud went away for a moment; a Google calendar is also
        // called Home. Holds waits instead of reading the wrong one.
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home")], links: ["k1": "cal-home"])
        XCTAssertEqual(book.states(calendars: [googleHome], targetID: nil)["k1"], .notHere)
    }

    func testTargetIsNeverASource() {
        let book = SourceBook(entries: [SourceEntry(key: "k1", title: "Work")])
        XCTAssertEqual(book.states(calendars: [work], targetID: "cal-work")["k1"], .notHere)
    }

    func testOneCalendarServesOneSource() {
        let book = SourceBook(entries: [SourceEntry(key: "a", title: "Home"), SourceEntry(key: "b", title: "Home")],
                              links: ["a": "cal-home"])
        let states = book.states(calendars: [home, googleHome], targetID: nil)
        XCTAssertEqual(states["a"], .linked("cal-home"))
        XCTAssertEqual(states["b"], .linked("cal-ghome"))
    }

    func testAdoptStoresNameMatchesAndNewTitles() {
        var book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home"), SourceEntry(key: "k2", title: "Fam")],
                              links: ["k2": "cal-family"])
        let states = book.states(calendars: [home, family], targetID: nil)
        XCTAssertTrue(book.adopt(states, calendars: [home, family]))
        XCTAssertEqual(book.links["k1"], "cal-home")
        XCTAssertEqual(book.entries.first { $0.key == "k2" }?.title, "Family")
        XCTAssertFalse(book.adopt(book.states(calendars: [home, family], targetID: nil), calendars: [home, family]))
    }

    // MARK: Which blocks this device may delete

    func testVisibleSetLeavesOutSourcesNotHere() {
        let book = SourceBook(
            entries: [SourceEntry(key: "k-home", title: "Home"), SourceEntry(key: "cal-family", title: "Travel")],
            removedKeys: ["k-old"],
            links: ["k-home": "cal-home", "cal-family": SourceBook.notHere]
        )
        let calendars = [home, family, work]
        let states = book.states(calendars: calendars, targetID: "cal-work")
        let visible = book.visibleSourceIDs(states, calendars: calendars, targetID: "cal-work")
        XCTAssertTrue(visible.contains("k-home"))
        XCTAssertTrue(visible.contains("cal-home"))
        XCTAssertTrue(visible.contains("k-old"))
        XCTAssertFalse(visible.contains("cal-work"))
        // Its key looks like a calendar here, but the person said it is not.
        XCTAssertFalse(visible.contains("cal-family"))
    }

    func testPlannerKeepsBlocksOfASourceNotHereAndClearsRemovedOnes() {
        let book = SourceBook(
            entries: [SourceEntry(key: "travel", title: "Travel", addedOn: "Mac")],
            removedKeys: ["gone"]
        )
        let calendars = [home, work]
        let states = book.states(calendars: calendars, targetID: "cal-work")
        let settings = makeSettings(visible: book.visibleSourceIDs(states, calendars: calendars, targetID: "cal-work"))
        let plan = makePlan([], [
            block("b-travel", "2026-11-19 15:00", "2026-11-19 16:00", source: "travel"),
            block("b-gone", "2026-11-20 15:00", "2026-11-20 16:00", source: "gone"),
        ], settings: settings, allowMassDelete: true)
        XCTAssertEqual(plan.deleteIDs, ["b-gone"])
    }

    // MARK: Changes

    func testTickingTakesOverASourceFromTheOtherDevice() {
        var book = SourceBook(entries: [SourceEntry(key: "mac-home", title: "Home", addedOn: "Mac")],
                              links: ["mac-home": SourceBook.notHere])
        let states = book.states(calendars: [home], targetID: nil)
        book.add(home, states: states, device: "iPhone")
        XCTAssertEqual(book.entries.count, 1)
        XCTAssertEqual(book.links["mac-home"], "cal-home")
    }

    func testTickingANewCalendarMakesANewKey() {
        var book = SourceBook()
        book.add(family, states: [:], device: "iPhone")
        XCTAssertEqual(book.entries.count, 1)
        let entry = book.entries[0]
        XCTAssertEqual(entry.title, "Family")
        XCTAssertEqual(entry.addedOn, "iPhone")
        XCTAssertEqual(entry.key.count, 12)
        XCTAssertFalse(entry.key.contains(":"))
        XCTAssertEqual(book.links[entry.key], "cal-family")
        // The key survives the marker.
        let marker = Marker(sourceID: entry.key, nonce: "n1")
        XCTAssertEqual(Marker(notes: marker.notes), marker)
    }

    func testTickingALinkedCalendarAgainChangesNothing() {
        var book = SourceBook()
        book.add(family, states: [:], device: "Mac")
        let before = book
        book.add(family, states: book.states(calendars: [family], targetID: nil), device: "Mac")
        XCTAssertEqual(book, before)
    }

    func testRemoveKeepsTheKeyForClearingBlocks() {
        var book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home")], links: ["k1": "cal-home"])
        book.remove("k1")
        XCTAssertTrue(book.entries.isEmpty)
        XCTAssertNil(book.links["k1"])
        XCTAssertEqual(book.removedKeys, ["k1"])
        for index in 0..<60 { book.remove("x\(index)") }
        XCTAssertEqual(book.removedKeys.count, SourceBook.removedLimit)
        XCTAssertEqual(book.removedKeys.last, "x59")
    }

    func testLinkTakesTheCalendarFromAnotherSource() {
        var book = SourceBook(entries: [SourceEntry(key: "a", title: "Home"), SourceEntry(key: "b", title: "Travel")],
                              links: ["a": "cal-home"])
        book.link("b", to: "cal-home")
        XCTAssertNil(book.links["a"])
        XCTAssertEqual(book.links["b"], "cal-home")
    }

    func testBookSurvivesSaving() throws {
        var book = SourceBook(entries: [SourceEntry(key: "k1", title: "Home", addedOn: "Mac")], removedKeys: ["old"])
        book.markNotHere("k1")
        let data = try JSONEncoder().encode(book)
        XCTAssertEqual(try JSONDecoder().decode(SourceBook.self, from: data), book)
    }

    // MARK: Texts (mockups S6iPhone and S6Mac)

    func testSameNameQuestionText() {
        let entry = SourceEntry(key: "k1", title: "Home", addedOn: "Mac")
        let question = SourceQuestion.make(for: entry, state: .choose(["a", "b"]), calendars: [], linkedIDs: [],
                                           targetID: nil, device: "iPhone")
        XCTAssertEqual(question.mode, .sameName)
        XCTAssertEqual(question.heading(), "Which “Home” do you mean?")
        XCTAssertEqual(question.body(on: "iPhone"),
                       "Your Mac uses a calendar called “Home”. This iPhone has two with that name. Pick the right one.")
        XCTAssertEqual(question.listLabel(on: "iPhone"), "Calendars called “Home”")
        XCTAssertEqual(question.whyText,
                       "Holds finds your calendars by name. Two have the same name here, so you pick once and Holds remembers.")
    }

    func testPickQuestionListsFreeCalendarsOnly() {
        let entry = SourceEntry(key: "k1", title: "Travel", addedOn: "Mac")
        let question = SourceQuestion.make(for: entry, state: .notHere, calendars: [home, family, work],
                                           linkedIDs: ["cal-home"], targetID: "cal-work", device: "iPhone")
        XCTAssertEqual(question.mode, .pick)
        XCTAssertEqual(question.candidates, ["cal-family"])
        XCTAssertEqual(question.heading(), "Pick a calendar for “Travel”")
    }

    func testNotHereTexts() {
        let entry = SourceEntry(key: "k1", title: "Travel", addedOn: "Mac")
        XCTAssertEqual(SourceText.status(.notHere, on: "iPhone"), "Not on this iPhone")
        XCTAssertEqual(SourceText.fromTag(entry, on: "iPhone"), "From your Mac")
        XCTAssertNil(SourceText.fromTag(entry, on: "Mac"))
        XCTAssertEqual(SourceText.note(entry, state: .notHere, on: "iPhone"),
                       "You added Travel on your Mac. This iPhone doesn't have it, so Holds skips it here.")
        XCTAssertEqual(SourceText.removeNote(entry, target: "Work"),
                       "Removing it stops Travel on all your devices and deletes its blocks from Work.")
    }
}
