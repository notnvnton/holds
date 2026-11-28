import CoreGraphics
import XCTest
@testable import HoldsUI

/// Where the Mac's cards go (first build of stage 6).
final class CardPlacementTests: XCTestCase {

    private let size = CGSize(width: 312, height: 300)

    /// 3 Days: room on the right of a plan in the first column.
    func testDetailsGoRightWhenThereIsRoom() {
        let anchor = CGRect(x: 60, y: 400, width: 250, height: 100)
        let bounds = CGRect(x: 52, y: 200, width: 800, height: 600)
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        XCTAssertEqual(placement.side, .right)
        XCTAssertEqual(placement.origin.x, 318)
        XCTAssertEqual(placement.origin.y, 384)
    }

    /// Last column of a week: no room on the right, room on the left.
    func testDetailsGoLeftAtTheRightEdge() {
        let anchor = CGRect(x: 700, y: 400, width: 100, height: 50)
        let bounds = CGRect(x: 52, y: 0, width: 760, height: 900)
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        XCTAssertEqual(placement.side, .left)
        XCTAssertEqual(placement.origin.x, 380)
    }

    /// Day: one wide column, no room on either side.
    func testDetailsGoOverAFullWidthPlan() {
        let anchor = CGRect(x: 52, y: 400, width: 700, height: 50)
        let bounds = CGRect(x: 52, y: 0, width: 700, height: 900)
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        XCTAssertEqual(placement.side, .over)
        XCTAssertEqual(placement.origin.x, 432)
    }

    /// A plan near the bottom of what is on screen: the card moves up to stay
    /// visible, and its arrow still points at the plan.
    func testDetailsStayOnScreenNearTheBottom() {
        let anchor = CGRect(x: 60, y: 760, width: 200, height: 40)
        let bounds = CGRect(x: 52, y: 300, width: 800, height: 520)
        let placement = CardPlacement.beside(anchor: anchor, size: size, bounds: bounds)
        XCTAssertEqual(placement.origin.y, 512)
        XCTAssertEqual(placement.arrowY, 262)
    }

    /// Anton's case, 2026-11-28 00:37: a plan 13:00 to 15:00 with the bottom
    /// of the window at about 17:00. The editor goes above the plan.
    func testEditorGoesAboveWhenTheBottomIsNear() {
        let plan = CGRect(x: 52, y: 650, width: 500, height: 100)
        XCTAssertEqual(CardPlacement.editorTop(plan: plan, height: 104, visibleTop: 400, visibleBottom: 800), 540)
        XCTAssertEqual(CardPlacement.editorTop(plan: plan, height: 104, visibleTop: 400, visibleBottom: 900), 756)
    }

    /// A plan taller than the window: the editor sits at the bottom of what is on screen.
    func testEditorInATallPlan() {
        let plan = CGRect(x: 52, y: 100, width: 500, height: 800)
        XCTAssertEqual(CardPlacement.editorTop(plan: plan, height: 104, visibleTop: 300, visibleBottom: 700), 590)
    }

    /// Month: the mockup's sizes, the lines under the number, "+N more".
    func testMonthLines() {
        XCTAssertEqual(MonthLines.lines(fitting: 88), 3)
        XCTAssertEqual(MonthLines.lines(fitting: 60), 1)
        XCTAssertNil(MonthLines.line(atY: 29))
        XCTAssertEqual(MonthLines.line(atY: 30), 0)
        XCTAssertEqual(MonthLines.line(atY: 48), 0)
        XCTAssertEqual(MonthLines.line(atY: 49), 1)
        XCTAssertTrue(MonthLines.shown(total: 3, lines: 3) == (3, 0))
        XCTAssertTrue(MonthLines.shown(total: 5, lines: 3) == (2, 3))
        XCTAssertTrue(MonthLines.shown(total: 2, lines: 0) == (0, 2))
    }
}
