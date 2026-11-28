import CoreGraphics
import XCTest
@testable import HoldsUI

/// Reminders at the same time stand side by side (build 6D.1).
final class ReminderStackTests: XCTestCase {

    func testTwoAtTheSameTimeShareTheWidth() {
        let result = ReminderStack.layout([540, 540], rowHeight: 18, maxColumns: 3)
        XCTAssertEqual(result.places.map(\.column), [0, 1])
        XCTAssertEqual(result.places.map(\.columns), [2, 2])
        XCTAssertEqual(result.places.map(\.top), [540, 540])
        XCTAssertTrue(result.more.isEmpty)
    }

    func testApartRowsKeepTheWholeWidth() {
        let result = ReminderStack.layout([540, 756], rowHeight: 18, maxColumns: 3)
        XCTAssertEqual(result.places.map(\.columns), [1, 1])
    }

    func testTenAtOnceShowTwoAndPlusEight() {
        let result = ReminderStack.layout(Array(repeating: 540, count: 10), rowHeight: 18, maxColumns: 3)
        XCTAssertEqual(result.places.map(\.index), [0, 1])
        XCTAssertEqual(result.more, [ReminderStack.More(column: 2, columns: 3, top: 540, count: 8)])
        XCTAssertEqual(ReminderStack.moreText(result.more[0]), "+8")
    }

    func testOneColumnSaysHowMany() {
        let result = ReminderStack.layout([540, 540], rowHeight: 18, maxColumns: 1)
        XCTAssertTrue(result.places.isEmpty)
        XCTAssertEqual(ReminderStack.moreText(result.more[0]), "2 reminders")
    }
}
