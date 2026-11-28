import CoreGraphics
import XCTest
@testable import HoldsUI

/// Build 6D.2: the list that unfolds from "+N" holds the whole group.
final class ReminderGroupTests: XCTestCase {
    func testGroupAtSharedTime() {
        // Four at 100, then one alone at 300.
        let ys: [CGFloat] = [100, 100, 100, 100, 300]
        XCTAssertEqual(ReminderStack.group(at: 100, in: ys, rowHeight: 18), 0..<4)
        XCTAssertEqual(ReminderStack.group(at: 300, in: ys, rowHeight: 18), 4..<5)
    }

    func testGroupJoinsOverlappingRows() {
        // 100 and 110 overlap (row 18 high); 140 starts after both end.
        let ys: [CGFloat] = [100, 110, 140]
        XCTAssertEqual(ReminderStack.group(at: 100, in: ys, rowHeight: 18), 0..<2)
        XCTAssertNil(ReminderStack.group(at: 110, in: ys, rowHeight: 18))
    }

    func testGroupMatchesTheMoreOfLayout() {
        let ys: [CGFloat] = [50, 50, 50, 50, 50]
        let stack = ReminderStack.layout(ys, rowHeight: 18, maxColumns: 2)
        XCTAssertEqual(stack.more.count, 1)
        XCTAssertEqual(ReminderStack.group(at: stack.more[0].top, in: ys, rowHeight: 18), 0..<5)
    }

    func testGroupHead() {
        let date = Date(timeIntervalSinceReferenceDate: 0)
        XCTAssertTrue(ReminderText.groupHead(date, count: 4).hasSuffix(" · 4 reminders"))
        XCTAssertTrue(ReminderText.groupHead(date, count: 1).hasSuffix(" · 1 reminder"))
    }
}
