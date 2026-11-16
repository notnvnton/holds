import XCTest
@testable import SyncCore

final class SyncPlannerTests: XCTestCase {

    // MARK: Everyday cases

    func testCreatesBlockForNewPersonalEvent() {
        let plan = makePlan([personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")], [])

        XCTAssertEqual(plan.create.count, 1)
        XCTAssertEqual(plan.create.first?.interval, slot("2026-11-19 15:00", "2026-11-19 16:00"))
        XCTAssertEqual(plan.create.first?.title, "Busy 🔒")
        XCTAssertEqual(Marker(notes: plan.create.first?.notes), Marker(sourceID: "home", nonce: "n1"))
        XCTAssertTrue(plan.deleteIDs.isEmpty)
        XCTAssertTrue(plan.renameIDs.isEmpty)
    }

    func testBlockCarriesNothingFromThePersonalEvent() {
        let plan = makePlan([personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")], [])

        XCTAssertEqual(plan.create.count, 1)
        XCTAssertFalse(plan.create.first?.notes.contains("Dentist") ?? true)
        XCTAssertFalse(plan.create.first?.title.contains("Dentist") ?? true)
    }

    func testNothingToDoWhenAlreadyInSync() {
        let plan = makePlan(
            [personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")],
            [block("b1", "2026-11-19 15:00", "2026-11-19 16:00")]
        )

        XCTAssertTrue(plan.isEmpty)
        XCTAssertNil(plan.heldBack)
    }

    // MARK: Recurring plans

    func testMovingOneOccurrenceChangesOneBlock() {
        // Weekly German class: this Friday moved from 15:00 to 16:00.
        let sources = [
            personal("Deutsch", "2026-11-20 16:00", "2026-11-20 17:30"),
            personal("Deutsch", "2026-11-27 15:00", "2026-11-27 16:30"),
        ]
        let target = [
            block("b20", "2026-11-20 15:00", "2026-11-20 16:30"),
            block("b27", "2026-11-27 15:00", "2026-11-27 16:30"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.deleteIDs, ["b20"])
        XCTAssertEqual(plan.create.map { $0.interval }, [slot("2026-11-20 16:00", "2026-11-20 17:30")])
    }

    func testCancellingOneOccurrenceRemovesOneBlock() {
        let sources = [
            personal("Sport", "2026-11-17 14:00", "2026-11-17 16:00"),
            personal("Sport", "2026-12-01 14:00", "2026-12-01 16:00"),
        ]
        let target = [
            block("b17", "2026-11-17 14:00", "2026-11-17 16:00"),
            block("b24", "2026-11-24 14:00", "2026-11-24 16:00"),
            block("b01", "2026-12-01 14:00", "2026-12-01 16:00"),
        ]
        let plan = makePlan(sources, target)

        XCTAssertEqual(plan.deleteIDs, ["b24"])
        XCTAssertTrue(plan.create.isEmpty)
    }

    func testTwoPlansInTheSameSlotGetOneBlock() {
        let sources = [
            personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00"),
            personal("Call mum", "2026-11-19 15:00", "2026-11-19 16:00"),
        ]
        let plan = makePlan(sources, [])

        XCTAssertEqual(plan.create.count, 1)
    }

    // MARK: Block title

    func testRenamesExistingBlocksWhenTitleChanges() {
        let plan = makePlan(
            [personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")],
            [block("b1", "2026-11-19 15:00", "2026-11-19 16:00", title: "Busy 🔒")],
            settings: makeSettings(title: "Занят")
        )

        XCTAssertEqual(plan.renameIDs, ["b1"])
        XCTAssertTrue(plan.create.isEmpty)
        XCTAssertTrue(plan.deleteIDs.isEmpty)
    }

    // MARK: Safety rules

    func testNeverTouchesEventsWithoutMarker() {
        let target = [
            meeting("m1", "Weekly sync", "2026-11-19 10:30", "2026-11-19 11:00"),
            meeting("m2", "Busy 🔒", "2026-11-20 09:00", "2026-11-20 10:00"),
        ]
        let plan = makePlan([], target)

        XCTAssertTrue(plan.isEmpty)
    }

    func testNoBlockWhenWorkCalendarAlreadyHasThatSlot() {
        // The same meeting sits in both calendars, or another tool already
        // placed its own placeholder there.
        let plan = makePlan(
            [personal("Team offsite", "2026-11-19 15:00", "2026-11-19 16:00")],
            [meeting("m1", "Team offsite", "2026-11-19 15:00", "2026-11-19 16:00")]
        )

        XCTAssertTrue(plan.isEmpty)
    }

    func testRemovesOwnBlockOnceARealEventTakesTheSlot() {
        let plan = makePlan(
            [personal("Team offsite", "2026-11-19 15:00", "2026-11-19 16:00")],
            [
                block("b1", "2026-11-19 15:00", "2026-11-19 16:00"),
                meeting("m1", "Team offsite", "2026-11-19 15:00", "2026-11-19 16:00"),
            ]
        )

        XCTAssertEqual(plan.deleteIDs, ["b1"])
        XCTAssertTrue(plan.create.isEmpty)
    }

    func testKeepsBlocksWhoseSourceThisDeviceCannotSee() {
        // This device only sees "home". The block belongs to "family".
        let plan = makePlan(
            [],
            [block("b1", "2026-11-19 15:00", "2026-11-19 16:00", source: "family")],
            settings: makeSettings(visible: ["home"])
        )

        XCTAssertTrue(plan.deleteIDs.isEmpty)
        XCTAssertNil(plan.heldBack)
    }

    func testDuplicateBlocksKeepTheSameSurvivorEverywhere() {
        // Two devices created the same block. The smaller nonce wins, so every
        // device picks the same one regardless of its local ids.
        let target = [
            block("x1", "2026-11-19 15:00", "2026-11-19 16:00", nonce: "bb"),
            block("x2", "2026-11-19 15:00", "2026-11-19 16:00", nonce: "aa"),
        ]
        let plan = makePlan([personal("Dentist", "2026-11-19 15:00", "2026-11-19 16:00")], target)

        XCTAssertEqual(plan.deleteIDs, ["x1"])
        XCTAssertTrue(plan.create.isEmpty)
    }

    func testMassDeleteIsHeldBackUntilConfirmed() {
        // The personal calendar suddenly looks empty: probably failed to load.
        let target = (1...6).map { day in
            block("b\(day)", "2026-11-2\(day) 15:00", "2026-11-2\(day) 16:00")
        }

        let cautious = makePlan([], target)
        XCTAssertTrue(cautious.deleteIDs.isEmpty)
        XCTAssertEqual(cautious.heldBack, .massDelete(count: 6))

        let confirmed = makePlan([], target, allowMassDelete: true)
        XCTAssertEqual(confirmed.deleteIDs.count, 6)
        XCTAssertNil(confirmed.heldBack)
    }

    func testSmallCleanupIsNotHeldBack() {
        let target = [
            block("b1", "2026-11-19 15:00", "2026-11-19 16:00"),
            block("b2", "2026-11-20 15:00", "2026-11-20 16:00"),
        ]
        let plan = makePlan([], target)

        XCTAssertEqual(plan.deleteIDs, ["b1", "b2"])
        XCTAssertNil(plan.heldBack)
    }

    func testIgnoresPersonalEventsThatAreHoldsBlocks() {
        // Loop protection: a mirrored copy of the work calendar must not feed itself.
        let plan = makePlan([personal("Busy 🔒", "2026-11-19 15:00", "2026-11-19 16:00", marker: true)], [])

        XCTAssertTrue(plan.isEmpty)
    }

    func testIgnoresCalendarsThatAreNotSelected() {
        let plan = makePlan([personal("Standup", "2026-11-19 10:00", "2026-11-19 10:15", source: "work-copy")], [])

        XCTAssertTrue(plan.isEmpty)
    }

    // MARK: Skip rules

    func testSkipsAllDayFreeAndDeclinedByDefault() {
        let sources = [
            personal("Holiday", "2026-11-18 00:00", "2026-11-19 00:00", allDay: true),
            personal("Maybe gym", "2026-11-19 07:00", "2026-11-19 08:00", free: true),
            personal("Party", "2026-11-20 20:00", "2026-11-20 23:00", declined: true),
        ]

        XCTAssertTrue(makePlan(sources, []).isEmpty)
    }

    func testSkipRulesCanBeTurnedOff() {
        var settings = makeSettings()
        settings.skipAllDay = false
        settings.skipFree = false
        settings.skipDeclined = false
        let sources = [
            personal("Holiday", "2026-11-18 00:00", "2026-11-19 00:00", allDay: true),
            personal("Maybe gym", "2026-11-19 07:00", "2026-11-19 08:00", free: true),
            personal("Party", "2026-11-20 20:00", "2026-11-20 23:00", declined: true),
        ]

        XCTAssertEqual(makePlan(sources, [], settings: settings).create.count, 3)
    }

    // MARK: Window

    func testIgnoresEverythingOutsideTheWindow() {
        let sources = [personal("Far future", "2027-06-01 10:00", "2027-06-01 11:00")]
        let target = [block("old", "2026-10-01 10:00", "2026-10-01 11:00")]
        let plan = makePlan(sources, target)

        XCTAssertTrue(plan.isEmpty)
    }

    // MARK: Time handling

    func testSecondsDoNotBreakMatching() {
        let start = at("2026-11-19 15:00")
        let end = at("2026-11-19 16:00")

        XCTAssertEqual(
            Interval(start: start.addingTimeInterval(20), end: end.addingTimeInterval(59)),
            Interval(start: start, end: end)
        )
    }

    func testSameMomentInAnotherTimeZoneIsTheSameSlot() {
        // 09:30 in Johannesburg is 08:30 in Berlin on 29 January. Both describe one moment.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Africa/Johannesburg")!
        let departure = calendar.date(from: DateComponents(year: 2027, month: 1, day: 29, hour: 9, minute: 30))!

        XCTAssertEqual(departure, at("2027-01-29 08:30"))
    }

    // MARK: Marker

    func testMarkerSurvivesTextAddedByServers() {
        let notes = "Some banner\n" + Marker(sourceID: "home", nonce: "3fa9c1").notes + "\nholds://block/5cf496b7"

        XCTAssertEqual(Marker(notes: notes), Marker(sourceID: "home", nonce: "3fa9c1"))
    }

    func testOrdinaryNotesAreNotAMarker() {
        XCTAssertNil(Marker(notes: nil))
        XCTAssertNil(Marker(notes: "Bring passport"))
        XCTAssertNil(Marker(notes: "holds:v1:"))
        XCTAssertNil(Marker(notes: "holds:v1:home"))
    }
}
