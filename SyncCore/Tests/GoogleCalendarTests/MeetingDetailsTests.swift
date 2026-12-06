import Foundation
import SyncCore
import XCTest
@testable import GoogleCalendar

/// One meeting read in full for its card.
final class MeetingDetailsTests: XCTestCase {
    private func parse(_ json: String) throws -> MeetingInfo? {
        try MeetingDetails.parse(Data(json.utf8))
    }

    func testReadsWhatTheCardShows() throws {
        let meeting = try XCTUnwrap(try parse("""
        {"status": "confirmed", "iCalUID": "u1", "summary": "Team sync",
         "description": "<b>Agenda</b><br>Zoom: <a href=\\"https://zoom.us/j/1\\">join</a>",
         "location": "Room 4", "start": {"dateTime": "2027-01-04T10:00:00+01:00"},
         "end": {"dateTime": "2027-01-04T11:00:00+01:00"},
         "hangoutLink": "https://meet.google.com/abc-defg-hij",
         "conferenceData": {"entryPoints": [{"entryPointType": "phone", "uri": "tel:+49-1"},
                                            {"entryPointType": "video", "uri": "https://meet.google.com/abc-defg-hij"}]},
         "organizer": {"email": "mark@example.com", "displayName": "Mark"},
         "attendees": [{"email": "mark@example.com", "displayName": "Mark", "responseStatus": "accepted"},
                       {"email": "me@example.com", "self": true, "responseStatus": "tentative"},
                       {"email": "room@resource.example.com", "resource": true, "responseStatus": "accepted"}]}
        """))
        XCTAssertEqual(meeting.title, "Team sync")
        XCTAssertEqual(meeting.notes, "Agenda\nZoom: join (https://zoom.us/j/1)")
        XCTAssertEqual(meeting.location, "Room 4")
        XCTAssertEqual(meeting.callTexts.first, "https://meet.google.com/abc-defg-hij")
        XCTAssertFalse(meeting.callTexts.contains("tel:+49-1"), "only video entry points")
        XCTAssertEqual(meeting.organizerName, "Mark")
        XCTAssertFalse(meeting.organizerIsSelf)
        XCTAssertEqual(meeting.guests.map(\.name), ["Mark", "me@example.com"], "rooms are not guests")
        XCTAssertEqual(meeting.myResponse, "tentative")
        XCTAssertTrue(meeting.hasGuests)
        XCTAssertFalse(meeting.isAllDay)
        XCTAssertEqual(meeting.iCalUID, "u1")
    }

    func testAllDayAndGone() throws {
        let day = try XCTUnwrap(try parse(#"{"summary": "Offsite", "start": {"date": "2027-01-04"}, "end": {"date": "2027-01-05"}}"#))
        XCTAssertTrue(day.isAllDay)
        XCTAssertFalse(day.hasGuests)
        XCTAssertEqual(day.start, Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4)),
                       "an all-day meeting starts at local midnight, as the device's copy")
        XCTAssertNil(try parse(#"{"status": "cancelled"}"#), "cancelled: gone")
        XCTAssertThrowsError(try parse("not json"), "unreadable is an error, not gone")
        XCTAssertThrowsError(try parse(#"{"summary": "No times"}"#))
    }
}
