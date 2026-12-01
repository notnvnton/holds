import Foundation
import XCTest
@testable import GoogleCalendar

// Build 10A.2: finding the meeting at Google and sending only our own answer.

private let meetingStart = Date(timeIntervalSince1970: 1_800_000_000)

private func listBody(start: Date = meetingStart, organizerSelf: Bool = false, selfIsOrganizer: Bool = false,
                      status: String = "needsAction", series: String? = nil, eventStatus: String = "confirmed") -> String {
    let time = ISO8601DateFormatter().string(from: start)
    let seriesPart = series.map { #", "recurringEventId": "\#($0)""# } ?? ""
    return """
    {"items": [{"id": "abc123_20270115T080000Z", "status": "\(eventStatus)"\(seriesPart),
      "start": {"dateTime": "\(time)"},
      "organizer": {"email": "mark@example.com", "displayName": "Mark Oster", "self": \(organizerSelf)},
      "attendees": [{"email": "anton@example.com", "self": true, "organizer": \(selfIsOrganizer), "responseStatus": "\(status)"}]}]}
    """
}

final class InvitationParseTests: XCTestCase {
    func testFindsTheGuestLineAndTheOrganizer() throws {
        let invitation = try XCTUnwrap(Invitation.pick(from: Data(listBody().utf8), start: meetingStart))
        XCTAssertEqual(invitation.eventID, "abc123_20270115T080000Z")
        XCTAssertEqual(invitation.selfEmail, "anton@example.com")
        XCTAssertEqual(invitation.answer, .needsAction)
        XCTAssertEqual(invitation.organizer, "Mark Oster")
        XCTAssertFalse(invitation.repeats)
    }

    func testOwnMeetingIsNoInvitation() {
        XCTAssertNil(Invitation.pick(from: Data(listBody(organizerSelf: true).utf8), start: meetingStart))
        XCTAssertNil(Invitation.pick(from: Data(listBody(selfIsOrganizer: true).utf8), start: meetingStart))
    }

    func testAnotherOccurrenceOrACancelledOneIsNotTaken() {
        XCTAssertNil(Invitation.pick(from: Data(listBody(start: meetingStart.addingTimeInterval(3600)).utf8), start: meetingStart))
        XCTAssertNil(Invitation.pick(from: Data(listBody(eventStatus: "cancelled").utf8), start: meetingStart))
    }

    func testASeriesOccurrenceKnowsItsSeries() throws {
        let invitation = try XCTUnwrap(Invitation.pick(from: Data(listBody(series: "abc123").utf8), start: meetingStart))
        XCTAssertTrue(invitation.repeats)
        XCTAssertEqual(invitation.seriesID, "abc123")
    }

    func testTheDeviceUIDLosesItsOccurrenceTail() {
        XCTAssertEqual(Invitation.baseUID("7uo5j5cf@google.com/RID=818334000"), "7uo5j5cf@google.com")
        XCTAssertEqual(Invitation.baseUID("615BFB83-6FD6"), "615BFB83-6FD6")
    }

    func testTheNoteNamesTheOrganizerByFirstName() {
        XCTAssertEqual(Invitation.answerNote(organizer: "Mark Oster"), "Mark gets your answer.")
        XCTAssertEqual(Invitation.answerNote(organizer: "mark@example.com"), "mark@example.com gets your answer.")
        XCTAssertEqual(Invitation.answerNote(organizer: nil), "The organizer gets your answer.")
    }

    func testOnlyPlainEventIDsMakeAnAddress() {
        XCTAssertTrue(Invitation.isSafeEventID("abc123_20270115T080000Z"))
        XCTAssertFalse(Invitation.isSafeEventID("../calendars/other"))
        XCTAssertFalse(Invitation.isSafeEventID("abc?x=1"))
        XCTAssertFalse(Invitation.isSafeEventID(""))
    }
}

@MainActor
final class InvitationAnswerTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.invitation.tests.\(UUID().uuidString)") ?? .standard

    private func signedIn(_ transport: StubTransport) -> GoogleAccount {
        let vault = MemoryVault(StoredGoogle(account: "anton@example.com", refreshToken: refreshToken))
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        return GoogleAccount(config: testConfig, vault: vault, transport: transport, defaults: defaults,
                             deviceKeys: .none, now: { meetingStart })
    }

    func testLookupAsksForOurLineOnlyAndFindsTheMeeting() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.contains("/calendars/primary/events?") ? (200, listBody(), [:]) : nil }
        let google = signedIn(transport)
        let found = await google.invitation(iCalUID: "uid@google.com", start: meetingStart)
        XCTAssertEqual(found?.answer, .needsAction)
        let lookup = try XCTUnwrap(transport.sent.last)
        XCTAssertTrue(lookup.url.contains("maxAttendees=1"))
        XCTAssertTrue(lookup.url.contains("iCalUID=uid%40google.com"))
        XCTAssertTrue(lookup.url.contains("singleEvents=true"))
        XCTAssertEqual(lookup.headers["Authorization"], "Bearer \(accessToken)")
    }

    func testAnswerSendsOnlyOurOwnLine() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "accepted"}]}"#, [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .needsAction, organizer: "Mark Oster")
        let kept = try await google.answer(invitation, with: .accepted, wholeSeries: false)
        XCTAssertEqual(kept, .accepted)

        let patch = try XCTUnwrap(transport.sent.last)
        XCTAssertEqual(patch.method, "PATCH")
        XCTAssertTrue(patch.url.hasPrefix("https://www.googleapis.com/calendar/v3/calendars/primary/events/abc123_20270115T080000Z?"))
        XCTAssertTrue(patch.url.contains("sendUpdates=all"))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(patch.body.utf8)) as? [String: Any])
        XCTAssertEqual(body["attendeesOmitted"] as? Bool, true)
        let attendees = try XCTUnwrap(body["attendees"] as? [[String: Any]])
        XCTAssertEqual(attendees.count, 1, "only our own line, never the guest list")
        XCTAssertEqual(attendees[0]["email"] as? String, "anton@example.com")
        XCTAssertEqual(attendees[0]["responseStatus"] as? String, "accepted")
        XCTAssertEqual(Set(body.keys), ["attendeesOmitted", "attendees"], "nothing else of the meeting changes")
    }

    func testWholeSeriesGoesToTheSeries() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "declined"}]}"#, [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .accepted, organizer: nil)
        _ = try await google.answer(invitation, with: .declined, wholeSeries: true)
        XCTAssertTrue(try XCTUnwrap(transport.sent.last).url.contains("/events/abc123?"))
    }

    func testAStrangeEventIDIsNeverSent() async {
        let transport = StubTransport()
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "../../users/me", seriesID: nil, selfEmail: "anton@example.com",
                                    answer: .needsAction, organizer: nil)
        do {
            _ = try await google.answer(invitation, with: .accepted, wholeSeries: false)
            XCTFail("must refuse")
        } catch {}
        XCTAssertFalse(transport.sent.contains { $0.method == "PATCH" })
    }

    func testAnOldAccessTokenIsReplacedOnce() async throws {
        let transport = StubTransport()
        var calls = 0
        transport.answer { sent in
            guard sent.url.contains("/calendars/primary/events?") else { return nil }
            calls += 1
            return calls == 1 ? (401, "{}", [:]) : (200, listBody(), [:])
        }
        let google = signedIn(transport)
        let found = await google.invitation(iCalUID: "uid@google.com", start: meetingStart)
        XCTAssertNotNil(found)
        XCTAssertEqual(calls, 2)
    }

    func testSignedOutLooksNothingUp() async {
        let transport = StubTransport()
        let google = GoogleAccount(config: testConfig, vault: MemoryVault(), transport: transport, defaults: defaults,
                                   deviceKeys: .none, now: { meetingStart })
        let found = await google.invitation(iCalUID: "uid@google.com", start: meetingStart)
        XCTAssertNil(found)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testTheLogNamesNoMeetingAndNoAddress() async {
        let transport = StubTransport()
        transport.answer { $0.url.contains("/calendars/primary/events?") ? (200, listBody(), [:]) : nil }
        let google = signedIn(transport)
        _ = await google.invitation(iCalUID: "uid@google.com", start: meetingStart)
        let text = google.log.map(\.text).joined(separator: "\n")
        for secret in ["uid@google.com", "Mark", "anton@example.com", "abc123", accessToken] {
            XCTAssertFalse(text.contains(secret), secret)
        }
    }

    /// Two quick taps on two buttons send one answer (Fable review 10A.2, 2).
    func testASecondTapWhileSendingSendsNothing() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.contains("/calendars/primary/events?") ? (200, listBody(), [:]) : nil }
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "accepted"}]}"#, [:]) : nil }
        let google = signedIn(transport)
        let card = InvitationCard(account: google, externalID: "uid@google.com", start: meetingStart)
        await card.load()
        XCTAssertNotNil(card.invitation)

        card.choose(.accepted)
        XCTAssertTrue(card.isSending, "busy at the tap itself")
        card.choose(.declined)
        for _ in 0..<200 where card.isSending { try await Task.sleep(nanoseconds: 10_000_000) }

        XCTAssertFalse(card.isSending)
        XCTAssertEqual(transport.sent.filter { $0.method == "PATCH" }.count, 1)
        XCTAssertEqual(card.invitation?.answer, .accepted)
    }
}
