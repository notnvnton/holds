import XCTest
@testable import SyncCore

/// Runs Apple's date detector, so the dates are checked against today.
final class PlanPhraseTests: XCTestCase {

    private func hour(_ date: Date?) -> Int? {
        date.map { Calendar.current.component(.hour, from: $0) }
    }

    func testTimeLeavesTheName() {
        let parts = PlanPhrase.split("Lunch with Max tomorrow at 1 PM")

        XCTAssertEqual(parts.title, "Lunch with Max")
        XCTAssertEqual(hour(parts.start), 13)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date())!
        XCTAssertTrue(Calendar.current.isDate(parts.start!, inSameDayAs: tomorrow))
    }

    func testLeadInWordGoesWithTheTime() {
        // What Siri passed on 2026-11-27.
        let parts = PlanPhrase.split("Plan a meeting for today at 7 PM")

        XCTAssertEqual(parts.title, "Plan a meeting")
        XCTAssertEqual(hour(parts.start), 19)
    }

    func testNameWithoutTimeStays() {
        XCTAssertEqual(PlanPhrase.split("  Gym ").title, "Gym")
        XCTAssertNil(PlanPhrase.split("Gym").start)
    }

    func testDayWithoutTimeIsNoStart() {
        let parts = PlanPhrase.split("Dinner on Monday")

        XCTAssertEqual(parts.title, "Dinner on Monday")
        XCTAssertNil(parts.start)
    }

    func testOnlyATimeLeavesNoName() {
        let parts = PlanPhrase.split("tomorrow at 9")

        XCTAssertEqual(parts.title, "")
        XCTAssertNotNil(parts.start)
    }

    func testDaySiriAlreadyTookLeavesTheName() {
        // What Siri passed on 2026-11-27: the time went into the start.
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)!
        let parts = PlanPhrase.split("Coffee for tomorrow", startingOn: nine)

        XCTAssertEqual(parts.title, "Coffee")
        XCTAssertNil(parts.start)
    }

    func testDayThatIsNotTheStartStays() {
        // A start two days from now: "tomorrow" in the name is another day.
        let calendar = Calendar.current
        let later = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: Date()))!
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: later)!
        let parts = PlanPhrase.split("Coffee for tomorrow", startingOn: nine)

        XCTAssertEqual(parts.title, "Coffee for tomorrow")
    }

    func testLeadInsGoOnlyAtTheEnd() {
        XCTAssertEqual(PlanPhrase.dropLeadIns("Call for help at"), "Call for help")
    }
}
