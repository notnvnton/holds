import SyncCore
import XCTest
@testable import HoldsUI

/// The card of a meeting only Google has yet (mockup S10Login3, screen 6).
final class MeetingCardTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func card(_ meeting: MeetingInfo) -> EventDetails {
        let item = DayItem(kind: .work, title: meeting.title,
                           interval: Interval(start: meeting.start, end: meeting.end), isAllDay: false,
                           eventID: "google:abc|0")
        return EventDetails(item: item, meeting: meeting, calendarTitle: "Work", accountTitle: "Google")
    }

    func testCardFromGoogle() {
        let meeting = MeetingInfo(
            title: "Team sync", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
            location: "https://meet.google.com/abc-defg-hij", notes: "Agenda",
            callTexts: ["https://meet.google.com/abc-defg-hij"], organizerName: "Mark", organizerIsSelf: false,
            hasGuests: true,
            guests: [.init(name: "Mark", response: "accepted", isSelf: false),
                     .init(name: "me", response: "needsAction", isSelf: true),
                     .init(name: "Ann", response: "declined", isSelf: false)],
            iCalUID: "u1", myResponse: "needsAction")
        let details = card(meeting)
        XCTAssertFalse(details.canOpenInCalendar, "no device copy: no button for Apple Calendar")
        XCTAssertEqual(details.call?.service, "Google Meet")
        XCTAssertNil(details.place, "a location that is only the call link is in the call card")
        XCTAssertEqual(details.guestSummary, "3 people · 1 going")
        XCTAssertEqual(details.invitedBy, "Mark")
        XCTAssertEqual(details.myStatus, "Not answered")
        XCTAssertTrue(details.mayBeInvitation)
        XCTAssertEqual(details.externalID, "u1")
        XCTAssertEqual(details.calendarLine, "Work · Google")
        XCTAssertTrue(details.guests.isEmpty)
    }

    func testFirstCardBeforeGoogleAnswers() {
        let meeting = MeetingInfo(title: " ", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                                  organizerIsSelf: true, hasGuests: true, iCalUID: nil, myResponse: nil)
        let details = card(meeting)
        XCTAssertEqual(details.title, "(No title)")
        XCTAssertNil(details.guestSummary)
        XCTAssertNil(details.invitedBy)
        XCTAssertFalse(details.mayBeInvitation, "own meeting: no invitation to answer")
    }
}
