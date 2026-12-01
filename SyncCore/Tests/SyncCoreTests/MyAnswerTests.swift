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

    // MARK: Build 10A.2b, "All of them"

    private func occurrence(_ day: Int, _ answer: MyAnswer?, series: String = "S") -> TargetEvent {
        TargetEvent(id: "\(series)|\(day)", interval: slot("2026-12-0\(day) 20:00", "2026-12-0\(day) 21:00"),
                    title: "Holds invite test", myAnswer: answer)
    }

    func testSeriesAnswerCoversEveryOccurrenceStillToCome() {
        let now = at("2026-12-02 21:30")
        var overrides = AnswerOverrides()
        let target = [occurrence(2, .notAnswered), occurrence(3, .notAnswered), occurrence(4, .notGoing),
                      occurrence(3, .notAnswered, series: "Other")]
        overrides.setSeries(.going, for: "S|3", from: now, now: now)
        XCTAssertEqual(overrides.answers(for: target, now: now), ["S|3": .going, "S|4": .going],
                       "the 2nd has ended, another series is left alone")
    }

    func testSeriesAnswerGoesOccurrenceByOccurrence() {
        let now = at("2026-12-01 18:00")
        var overrides = AnswerOverrides()
        overrides.setSeries(.going, for: "S|2", from: now, now: now)
        overrides.prune(target: [occurrence(2, .going), occurrence(3, .notAnswered)], now: now.addingTimeInterval(60))
        XCTAssertEqual(overrides.answers(for: [occurrence(2, .going), occurrence(3, .notAnswered)], now: now.addingTimeInterval(60)),
                       ["S|3": .going])
        // The calendar shows another answer for the 3rd later: the calendar wins.
        overrides.prune(target: [occurrence(3, .notGoing)], now: now.addingTimeInterval(120))
        XCTAssertEqual(overrides.answers(for: [occurrence(3, .notGoing)], now: now.addingTimeInterval(120)), [:])
    }

    func testSingleAnswerAfterTheSeriesWinsAndOneBeforeGivesWay() {
        let now = at("2026-12-01 18:00")
        var overrides = AnswerOverrides()
        let target = [occurrence(2, .notAnswered), occurrence(3, .notAnswered)]
        overrides.set(.notGoing, for: "S|2", now: now)
        overrides.setSeries(.going, for: "S|3", from: now, now: now)
        XCTAssertEqual(overrides.answers(for: target, now: now), ["S|2": .going, "S|3": .going])
        overrides.set(.maybe, for: "S|2", now: now)
        XCTAssertEqual(overrides.answers(for: target, now: now), ["S|2": .maybe, "S|3": .going])
    }

    /// "Decline this one, accept the others": a date already answered keeps
    /// its answer on screen too.
    func testAcceptTheOthersLeavesAnsweredDatesAlone() {
        let now = at("2026-12-01 18:00")
        var overrides = AnswerOverrides()
        let target = [occurrence(2, .notGoing), occurrence(3, .notAnswered), occurrence(4, .notAnswered)]
        overrides.setSeries(.going, for: "S|3", from: now, onlyNotAnswered: true, now: now)
        overrides.set(.notGoing, for: "S|3", now: now)
        XCTAssertEqual(overrides.answers(for: target, now: now), ["S|3": .notGoing, "S|4": .going])
    }

    /// Anton 2026-12-01 19:31: Wednesday declined on its own, then Thursday
    /// "Decline this one, accept the others" while the device still showed
    /// Wednesday as not answered. Wednesday stays declined on screen.
    func testAcceptTheOthersKeepsADateJustDeclinedOnItsOwn() {
        let now = at("2026-12-01 19:29")
        var overrides = AnswerOverrides()
        overrides.set(.notGoing, for: "S|2", now: now)
        overrides.setSeries(.going, for: "S|3", from: now, onlyNotAnswered: true, now: now)
        overrides.set(.notGoing, for: "S|3", now: now)
        let target = [occurrence(2, .notAnswered), occurrence(3, .notAnswered), occurrence(4, .notAnswered)]
        XCTAssertEqual(overrides.answers(for: target, now: now), ["S|2": .notGoing, "S|3": .notGoing, "S|4": .going])
    }

    func testSeriesAnswerExpires() {
        let now = at("2026-12-01 18:00")
        var overrides = AnswerOverrides(lifetime: 600)
        overrides.setSeries(.going, for: "S|2", from: now, now: now)
        XCTAssertTrue(overrides.answers(for: [occurrence(2, .notAnswered)], now: now.addingTimeInterval(600)).isEmpty)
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
