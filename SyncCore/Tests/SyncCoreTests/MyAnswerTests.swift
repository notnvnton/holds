import XCTest
@testable import SyncCore

/// Build 10A.2: the person's answer to an invitation, in the day model.
final class MyAnswerTests: XCTestCase {

    private func invite(_ id: String, _ answer: MyAnswer?) -> TargetEvent {
        TargetEvent(id: id, interval: slot("2026-11-19 11:00", "2026-11-19 12:00"), title: "Campaign review",
                    myAnswer: answer)
    }

    private func day(_ target: [TargetEvent], answers: [String: MyAnswer] = [:]) -> [DayItem] {
        DayModel.items(sources: [], target: target, settings: makeSettings(),
                       from: at("2026-11-19 00:00"), to: at("2026-11-20 00:00"), answers: answers)
    }

    func testGoogleWordsMapToAnswers() {
        XCTAssertEqual(MyAnswer(google: "needsAction"), .notAnswered)
        XCTAssertEqual(MyAnswer(google: "tentative"), .maybe)
        XCTAssertEqual(MyAnswer(google: "accepted"), .going)
        XCTAssertEqual(MyAnswer(google: "declined"), .notGoing)
        XCTAssertNil(MyAnswer(google: "Accepted"))
        XCTAssertNil(MyAnswer(google: ""))
    }

    func testOnlyNotAnsweredAndMaybeAreOpen() {
        XCTAssertTrue(MyAnswer.notAnswered.isOpen)
        XCTAssertTrue(MyAnswer.maybe.isOpen)
        XCTAssertFalse(MyAnswer.going.isOpen)
        XCTAssertFalse(MyAnswer.notGoing.isOpen)
    }

    func testWorkMeetingCarriesTheAnswer() {
        XCTAssertEqual(day([invite("m1", .notAnswered)]).first?.myAnswer, .notAnswered)
        XCTAssertNil(day([invite("m1", nil)]).first?.myAnswer)
    }

    func testAnswerSentFromHoldsWins() {
        let items = day([invite("m1", .notAnswered)], answers: ["m1": .going])
        XCTAssertEqual(items.first?.myAnswer, .going)
    }

    /// A meeting the person organizes never turns into an invitation.
    func testAnswerSentIsIgnoredWithoutAnInvitation() {
        let items = day([invite("m1", nil)], answers: ["m1": .maybe])
        XCTAssertNil(items.first?.myAnswer)
    }

    func testAnswerForAnotherMeetingChangesNothing() {
        let items = day([invite("m1", .notAnswered)], answers: ["m2": .going])
        XCTAssertEqual(items.first?.myAnswer, .notAnswered)
    }

    func testOverrideGoesWhenTheCalendarAgrees() {
        let now = at("2026-11-19 10:00")
        var overrides = AnswerOverrides()
        overrides.set(.going, for: "m1", now: now)

        overrides.prune(target: [invite("m1", .notAnswered)], now: now.addingTimeInterval(60))
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(60)), ["m1": .going])

        overrides.prune(target: [invite("m1", .going)], now: now.addingTimeInterval(120))
        XCTAssertTrue(overrides.isEmpty)
    }

    /// Changed in Google Calendar after Holds sent its answer: the calendar wins.
    func testOverrideGoesWhenTheCalendarMovesElsewhere() {
        let now = at("2026-11-19 10:00")
        var overrides = AnswerOverrides()
        overrides.set(.going, for: "m1", now: now)
        overrides.prune(target: [invite("m1", .notAnswered)], now: now.addingTimeInterval(1))
        overrides.prune(target: [invite("m1", .notAnswered)], now: now.addingTimeInterval(60))
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(60)), ["m1": .going])

        overrides.prune(target: [invite("m1", .notGoing)], now: now.addingTimeInterval(120))
        XCTAssertTrue(overrides.isEmpty)
    }

    func testOverrideStaysForAMeetingNotRead() {
        let now = at("2026-11-19 10:00")
        var overrides = AnswerOverrides()
        overrides.set(.maybe, for: "m1", now: now)
        overrides.prune(target: [], now: now.addingTimeInterval(60))
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(60)), ["m1": .maybe])
    }

    func testOverrideExpires() {
        let now = at("2026-11-19 10:00")
        var overrides = AnswerOverrides(lifetime: 600)
        overrides.set(.notGoing, for: "m1", now: now)
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(599)), ["m1": .notGoing])
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(600)), [:])
        overrides.prune(target: [], now: now.addingTimeInterval(600))
        XCTAssertTrue(overrides.isEmpty)
    }

    func testLaterAnswerReplacesEarlierOne() {
        let now = at("2026-11-19 10:00")
        var overrides = AnswerOverrides()
        overrides.set(.going, for: "m1", now: now)
        overrides.set(.maybe, for: "m1", now: now.addingTimeInterval(5))
        XCTAssertEqual(overrides.answers(now: now.addingTimeInterval(10)), ["m1": .maybe])
    }
}
