import XCTest
@testable import SyncCore

final class DayGapTests: XCTestCase {
    func testOneCardAtATime() {
        XCTAssertNil(DayGap.of(hasPersonal: true, hasWork: true))
        XCTAssertEqual(DayGap.of(hasPersonal: true, hasWork: false), .noWorkCalendar)
        XCTAssertEqual(DayGap.of(hasPersonal: false, hasWork: true), .noPersonalCalendar)
        XCTAssertEqual(DayGap.of(hasPersonal: false, hasWork: false), .noPersonalCalendar)
    }
}
