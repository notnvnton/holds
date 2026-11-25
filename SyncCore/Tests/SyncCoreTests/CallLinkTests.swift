import XCTest
@testable import SyncCore

/// Finding the video call in an event's URL, location and notes.
final class CallLinkTests: XCTestCase {

    func testMeetLinkInTheLocationIsFound() {
        let link = CallLink.find(in: [nil, "https://meet.google.com/abc-defg-hij", "Agenda"])
        XCTAssertEqual(link?.service, "Google Meet")
        XCTAssertEqual(link?.displayText, "meet.google.com/abc-defg-hij")
    }

    func testLinkInsideTheNotesTextIsFound() {
        let notes = "Hi Anton,\nJoin here: https://us02web.zoom.us/j/123456789?pwd=x\nThanks"
        let link = CallLink.find(in: [nil, "Office", notes])
        XCTAssertEqual(link?.service, "Zoom")
        XCTAssertEqual(link?.url.host, "us02web.zoom.us")
    }

    func testURLFieldWinsOverTheNotes() {
        let link = CallLink.find(in: ["https://teams.microsoft.com/l/meetup-join/1", nil,
                                      "https://meet.google.com/xyz-uvwx-rst"])
        XCTAssertEqual(link?.service, "Microsoft Teams")
    }

    func testOtherLinksAreNotCalls() {
        XCTAssertNil(CallLink.find(in: [nil, "https://maps.apple.com/?q=Lokal", "See https://example.com"]))
    }

    func testLookAlikeHostIsNotACall() {
        XCTAssertNil(CallLink.find(in: ["https://notzoom.us.example.com/j/1"]))
    }

    func testNothingToSearchGivesNothing() {
        XCTAssertNil(CallLink.find(in: [nil, "", nil]))
    }
}
