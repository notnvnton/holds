import XCTest
@testable import HoldsUI

/// Build 10A.2: which look each answer button gets.
final class AnswerLookTests: XCTestCase {

    func testChosenButtonsGetTheirLook() {
        XCTAssertEqual(AnswerLook(google: "accepted"), .going)
        XCTAssertEqual(AnswerLook(google: "tentative"), .maybe)
        XCTAssertEqual(AnswerLook(google: "declined"), .notGoing)
    }

    func testButtonsNotChosenStayOpen() {
        XCTAssertEqual(AnswerLook(google: nil), .open)
        XCTAssertEqual(AnswerLook(google: "needsAction"), .open)
        XCTAssertEqual(AnswerLook(google: "Accepted"), .open)
    }

    /// Only Accept and Decline turn green or red; Maybe keeps its grey.
    func testOnlyGoingAndNotGoingAreColoured() {
        XCTAssertTrue(AnswerLook.going.isColoured)
        XCTAssertTrue(AnswerLook.notGoing.isColoured)
        XCTAssertFalse(AnswerLook.maybe.isColoured)
        XCTAssertFalse(AnswerLook.open.isColoured)
    }
}
