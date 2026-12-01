import XCTest
@testable import SyncCore

final class PlanShapeTests: XCTestCase {

    func testMarkerCodeEndsAtHTML() {
        let html = "Placed by Holds<br>holds:v1:home:3fa9c1<br><br>---<br>Other text"
        XCTAssertEqual(Marker(notes: html), Marker(sourceID: "home", nonce: "3fa9c1"))
        let space = "Placed by Holds&nbsp;holds:v1:home:3fa9c1&nbsp;"
        XCTAssertEqual(Marker(notes: space), Marker(sourceID: "home", nonce: "3fa9c1"))
        let quoted = #"<a title="holds:v1:home:3fa9c1">x</a>"#
        XCTAssertEqual(Marker(notes: quoted), Marker(sourceID: "home", nonce: "3fa9c1"))
    }

    func testPlainMarkerIsReadAsBefore() {
        XCTAssertEqual(Marker(notes: Marker(sourceID: "home", nonce: "3fa9c1").notes),
                       Marker(sourceID: "home", nonce: "3fa9c1"))
        XCTAssertNil(Marker(notes: "holds:v1:home:<br>"))
    }

    func testSamePlanFromTwoReadsWithDifferentIDs() {
        let settings = makeSettings()
        let sources = [personal("Doctor", "2026-11-20 15:00", "2026-11-20 16:00"),
                       personal("Gym", "2026-11-21 18:00", "2026-11-21 19:00")]
        let deviceTarget = [block("device-1", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "aaa")]
        let googleTarget = [block("google_1", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "aaa")]
        let a = PlanShape(plan: SyncPlanner.plan(sources: sources, target: deviceTarget, settings: settings), target: deviceTarget)
        let b = PlanShape(plan: SyncPlanner.plan(sources: sources, target: googleTarget, settings: settings), target: googleTarget)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.summary, "create 1, delete 0, rename 0")
    }

    func testDifferentBlockIsNoticed() {
        let settings = makeSettings()
        let sources = [personal("Doctor", "2026-11-20 15:00", "2026-11-20 16:00")]
        let deviceTarget = [block("device-1", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "aaa")]
        let googleTarget: [TargetEvent] = []
        let a = PlanShape(plan: SyncPlanner.plan(sources: sources, target: deviceTarget, settings: settings), target: deviceTarget)
        let b = PlanShape(plan: SyncPlanner.plan(sources: sources, target: googleTarget, settings: settings), target: googleTarget)
        XCTAssertEqual(a.summary, "in sync")
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(PlanShape.blockCount(deviceTarget), 1)
        XCTAssertEqual(PlanShape.blockCount(googleTarget), 0)
    }

    func testRenameAndDeleteAreComparedByCode() {
        let settings = makeSettings(title: "Busy")
        let sources = [personal("Doctor", "2026-11-20 15:00", "2026-11-20 16:00")]
        let deviceTarget = [block("d1", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "aaa"),
                            block("d2", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "bbb")]
        let googleTarget = [block("g1", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "aaa"),
                            block("g2", "2026-11-20 15:00", "2026-11-20 16:00", nonce: "bbb")]
        let a = PlanShape(plan: SyncPlanner.plan(sources: sources, target: deviceTarget, settings: settings), target: deviceTarget)
        let b = PlanShape(plan: SyncPlanner.plan(sources: sources, target: googleTarget, settings: settings), target: googleTarget)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.delete, ["bbb"])
        XCTAssertEqual(a.rename, ["aaa"])
    }
}
