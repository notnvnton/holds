import Foundation
import XCTest
@testable import GoogleCalendar

// Build 10A.2: finding the meeting at Google and sending only our own answer.

/// Pauses asked for, kept instead of waited.
final class Pauses: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [TimeInterval] = []
    var all: [TimeInterval] { lock.withLock { kept } }
    func add(_ seconds: TimeInterval) { lock.withLock { kept.append(seconds) } }
}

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

    /// Build 10A.2b: dates of a series with their own answer, still to come.
    func testOwnAnswersAreTheComingExceptionsOfThisSeries() {
        let body = """
        {"items": [
          {"id": "abc123", "status": "confirmed", "attendees": [{"self": true, "responseStatus": "accepted"}]},
          {"id": "abc123_20270115T080000Z", "status": "confirmed", "recurringEventId": "abc123",
           "originalStartTime": {"dateTime": "2027-01-15T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]},
          {"id": "abc123_20270116T080000Z", "status": "cancelled", "recurringEventId": "abc123",
           "originalStartTime": {"dateTime": "2027-01-16T08:00:00Z"}},
          {"id": "abc123_20260101T080000Z", "status": "confirmed", "recurringEventId": "abc123",
           "originalStartTime": {"dateTime": "2026-01-01T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]},
          {"id": "other_20270115T080000Z", "status": "confirmed", "recurringEventId": "other",
           "originalStartTime": {"dateTime": "2027-01-15T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]},
          {"id": "abc123_20270117", "status": "confirmed", "recurringEventId": "abc123",
           "originalStartTime": {"date": "2027-01-17"}, "attendees": [{"self": true, "responseStatus": "tentative"}]},
          {"id": "../bad", "status": "confirmed", "recurringEventId": "abc123",
           "originalStartTime": {"dateTime": "2027-01-18T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]}
        ]}
        """
        let found = Invitation.ownAnswers(from: Data(body.utf8), seriesID: "abc123", after: meetingStart)
        XCTAssertEqual(found, [SeriesException(eventID: "abc123_20270115T080000Z", answer: .declined),
                               SeriesException(eventID: "abc123_20270117", answer: .tentative)])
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
        let pauses = self.pauses
        return GoogleAccount(config: testConfig, vault: vault, transport: transport, defaults: defaults,
                             deviceKeys: .none, now: { meetingStart }, pause: { seconds in pauses.add(seconds) })
    }

    private let pauses = Pauses()

    /// Build 10A.2b: the pause between the series and the dates comes
    /// before anything else is sent about a date.
    func testAPauseComesBeforeTheDatesAreAnswered() async throws {
        let transport = StubTransport()
        transport.answer { sent in
            guard sent.method == "PATCH" else { return nil }
            let status = sent.body.contains("declined") ? "declined" : "accepted"
            return (200, #"{"attendees": [{"self": true, "responseStatus": "\#(status)"}]}"#, [:])
        }
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (200, #"{"items": []}"#, [:]) : nil }
        let google = signedIn(transport)
        let thursday = Invitation(eventID: "abc123_20270116T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                  answer: .needsAction, organizer: nil)
        _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
        XCTAssertEqual(pauses.all, [GoogleAccount.answerGap])
        XCTAssertGreaterThan(GoogleAccount.answerGap, 1, "longer than the one-second stamp")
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
        transport.answer { $0.method == "GET" && $0.url.contains("/calendars/primary/events?") ? (200, #"{"items": []}"#, [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .accepted, organizer: nil)
        _ = try await google.answer(invitation, with: .declined, wholeSeries: true, iCalUID: "uid@google.com")
        let patches = transport.sent.filter { $0.method == "PATCH" }
        XCTAssertEqual(patches.count, 1)
        XCTAssertTrue(patches[0].url.contains("/events/abc123?"))
        XCTAssertTrue(google.log.contains { $0.text.contains("whole series, 0 dates changed separately") })
    }

    /// Build 10A.2b (probe 2026-12-01 18:19): a date declined on its own
    /// stayed declined after "All of them". Now it is answered as well.
    func testWholeSeriesAlsoAnswersADateWithItsOwnAnswer() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "accepted"}]}"#, [:]) : nil }
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("/calendars/primary/events?") else { return nil }
            return (200, """
            {"items": [
              {"id": "abc123_20270115T080000Z", "status": "confirmed", "recurringEventId": "abc123",
               "originalStartTime": {"dateTime": "2027-01-15T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]},
              {"id": "abc123_20270116T080000Z", "status": "confirmed", "recurringEventId": "abc123",
               "originalStartTime": {"dateTime": "2027-01-16T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "accepted"}]}
            ]}
            """, [:])
        }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .declined, organizer: nil)
        let kept = try await google.answer(invitation, with: .accepted, wholeSeries: true, iCalUID: "uid@google.com")
        XCTAssertEqual(kept, .accepted)

        let patches = transport.sent.filter { $0.method == "PATCH" }
        XCTAssertEqual(patches.map { $0.url.contains("/events/abc123?") }, [true, false], "the series first")
        XCTAssertTrue(patches[1].url.contains("/events/abc123_20270115T080000Z?"), "only the date that differs")
        let lookup = try XCTUnwrap(transport.sent.first { $0.method == "GET" && $0.url.contains("iCalUID=") })
        XCTAssertFalse(lookup.url.contains("singleEvents"), "exceptions come only without singleEvents")
        XCTAssertTrue(lookup.url.contains("maxAttendees=1"))
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("whole series, 1 date changed separately"))
        for secret in ["abc123", "uid@google.com", "anton@example.com"] { XCTAssertFalse(text.contains(secret), secret) }
    }

    // MARK: Build 10A.2b, mockup S10gSeriesAnswer

    func testTheVerbIsOnEveryChoice() {
        XCTAssertEqual(InvitationAnswer.declined.seriesChoices.map { InvitationAnswer.declined.label($0) },
                       ["Decline this one", "Decline this one, accept the others", "Decline all"])
        XCTAssertEqual(InvitationAnswer.accepted.seriesChoices.map { InvitationAnswer.accepted.label($0) },
                       ["Accept this one", "Accept all"])
        XCTAssertEqual(InvitationAnswer.tentative.seriesChoices.map { InvitationAnswer.tentative.label($0) },
                       ["Maybe for this one", "Maybe for all"])
    }

    /// Anton 2026-12-01 19:25: Wednesday declined on its own, then Thursday
    /// "Decline this one, accept the others". Google turns Wednesday to
    /// accepted with the series; Holds puts the decline back, then declines
    /// Thursday. Friday, never answered, simply follows the series.
    func testDeclineThisOneAcceptTheOthersKeepsDatesAnsweredOnTheirOwn() async throws {
        let transport = StubTransport()
        transport.answer { sent in
            guard sent.method == "PATCH" else { return nil }
            let status = sent.body.contains("declined") ? "declined" : "accepted"
            return (200, #"{"attendees": [{"self": true, "responseStatus": "\#(status)"}]}"#, [:])
        }
        var reads = 0
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("iCalUID=") else { return nil }
            reads += 1
            let wednesday = reads == 1 ? "declined" : "accepted"
            return (200, """
            {"items": [
              {"id": "abc123_20270115T080000Z", "status": "confirmed", "recurringEventId": "abc123",
               "originalStartTime": {"dateTime": "2027-01-15T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "\(wednesday)"}]}
            ]}
            """, [:])
        }
        let google = signedIn(transport)
        let thursday = Invitation(eventID: "abc123_20270116T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                  answer: .needsAction, organizer: nil)
        let kept = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
        XCTAssertEqual(kept, .declined)
        XCTAssertEqual(reads, 2, "read before the series changes, and after")

        let patches = transport.sent.filter { $0.method == "PATCH" }
        XCTAssertEqual(patches.count, 3)
        XCTAssertTrue(patches[0].url.contains("/events/abc123?") && patches[0].body.contains("accepted"), "the series first")
        XCTAssertTrue(patches[1].url.contains("/events/abc123_20270115T080000Z?") && patches[1].body.contains("declined"),
                      "Wednesday gets its decline back")
        XCTAssertTrue(patches[2].url.contains("/events/abc123_20270116T080000Z?") && patches[2].body.contains("declined"),
                      "Thursday last")
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("answer sent (declined this date, accepted the others, 1 date kept their own answer, 1 put back)"))
        for secret in ["abc123", "uid@google.com", "anton@example.com"] { XCTAssertFalse(text.contains(secret), secret) }
    }

    /// When Google left the date alone (the series answer did not change),
    /// nothing is sent for it.
    func testADateGoogleLeftAloneIsNotSentAgain() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "declined"}]}"#, [:]) : nil }
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("iCalUID=") else { return nil }
            return (200, """
            {"items": [{"id": "abc123_20270115T080000Z", "status": "confirmed", "recurringEventId": "abc123",
              "originalStartTime": {"dateTime": "2027-01-15T08:00:00Z"}, "attendees": [{"self": true, "responseStatus": "declined"}]}]}
            """, [:])
        }
        let google = signedIn(transport)
        let thursday = Invitation(eventID: "abc123_20270116T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                  answer: .needsAction, organizer: nil)
        _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
        XCTAssertFalse(transport.sent.contains { $0.method == "PATCH" && $0.url.contains("abc123_20270115T080000Z") })
    }

    func testNothingIsSentWhenTheDatesCantBeRead() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (500, "{}", [:]) : nil }
        let google = signedIn(transport)
        let thursday = Invitation(eventID: "abc123_20270116T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                  answer: .needsAction, organizer: nil)
        do {
            _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
            XCTFail("must stop")
        } catch {
            XCTAssertFalse(error is PartlyAnswered)
        }
        XCTAssertFalse(transport.sent.contains { $0.method == "PATCH" })
    }

    func testOthersAcceptedButThisDateNotDeclinedIsSaidPlainly() async throws {
        let transport = StubTransport()
        transport.answer { sent in
            guard sent.method == "PATCH" else { return nil }
            if sent.url.contains("/events/abc123_20270115T080000Z?") { return (500, "{}", [:]) }
            return (200, #"{"attendees": [{"self": true, "responseStatus": "accepted"}]}"#, [:])
        }
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (200, #"{"items": []}"#, [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .needsAction, organizer: nil)
        do {
            _ = try await google.declineThisAcceptOthers(invitation, iCalUID: "uid@google.com")
            XCTFail("must say the decline did not go")
        } catch {
            XCTAssertTrue(error is PartlyAnswered)
        }
        XCTAssertTrue(google.log.contains { $0.text.contains("other dates accepted, this date not declined") })
    }

    func testOneDateLooksUpNoOtherDates() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "accepted"}]}"#, [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .declined, organizer: nil)
        _ = try await google.answer(invitation, with: .accepted, wholeSeries: false, iCalUID: "uid@google.com")
        XCTAssertFalse(transport.sent.contains { $0.method == "GET" && $0.url.contains("/calendars/primary/events?") })
        XCTAssertEqual(transport.sent.filter { $0.method == "PATCH" }.count, 1)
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

    // MARK: Build 10A.2b, review 2026-12-01 20:35

    private func dates(_ answers: [String], from day: Int = 15) -> String {
        let items = answers.enumerated().map { index, answer in
            let date = String(format: "202701%02dT080000Z", day + index)
            let time = String(format: "2027-01-%02dT08:00:00Z", day + index)
            return """
            {"id": "abc123_\(date)", "status": "confirmed", "recurringEventId": "abc123",
             "originalStartTime": {"dateTime": "\(time)"}, "attendees": [{"self": true, "responseStatus": "\(answer)"}]}
            """
        }
        return #"{"items": ["# + items.joined(separator: ",") + "]}"
    }

    private var thursday: Invitation {
        Invitation(eventID: "abc123_20270216T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                   answer: .needsAction, organizer: nil)
    }

    /// Review, 1: the first try stopped after the series was accepted, so
    /// Google now shows Wednesday accepted. The retry still puts back the
    /// decline it read the first time.
    func testARetryPutsBackWhatTheFirstTryRead() async throws {
        let transport = StubTransport()
        transport.answer { sent in
            guard sent.method == "PATCH" else { return nil }
            let status = sent.body.contains("declined") ? "declined" : "accepted"
            return (200, #"{"attendees": [{"self": true, "responseStatus": "\#(status)"}]}"#, [:])
        }
        var reads = 0
        let wednesdayDeclined = dates(["declined"])
        let wednesdayAccepted = dates(["accepted"])
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("iCalUID=") else { return nil }
            reads += 1
            switch reads {
            case 1: return (200, wednesdayDeclined, [:])
            case 2: return (500, "{}", [:])
            default: return (200, wednesdayAccepted, [:])
            }
        }
        let google = signedIn(transport)
        do {
            _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
            XCTFail("the first try stops half way")
        } catch let partly as PartlyAnswered {
            XCTAssertEqual(partly, PartlyAnswered(kept: .accepted, missing: .thisDate))
        }
        let kept = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
        XCTAssertEqual(kept, .declined)
        let wednesday = transport.sent.filter { $0.method == "PATCH" && $0.url.contains("/events/abc123_20270115T080000Z?") }
        XCTAssertEqual(wednesday.count, 1)
        XCTAssertTrue(wednesday[0].body.contains("declined"), "Wednesday gets its decline back on the retry")
    }

    /// Review, 3: only dates Google will turn to "accepted" count toward
    /// the limit; 25 accepted ones and one decline go through.
    func testAcceptedDatesDoNotCountTowardTheLimit() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "declined"}]}"#, [:]) : nil }
        let body = dates(Array(repeating: "accepted", count: 25) + ["declined"], from: 1)
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (200, body, [:]) : nil }
        let google = signedIn(transport)
        let kept = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
        XCTAssertEqual(kept, .declined)
    }

    func testTooManyDatesStopsBeforeAnythingIsSent() async throws {
        let transport = StubTransport()
        let body = dates(Array(repeating: "declined", count: 21), from: 1)
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (200, body, [:]) : nil }
        let google = signedIn(transport)
        do {
            _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
            XCTFail("must stop")
        } catch {
            XCTAssertTrue(error is TooManyDates)
        }
        XCTAssertFalse(transport.sent.contains { $0.method == "PATCH" })
    }

    /// Review, 5: a second page is never half answered.
    func testASecondPageStopsBeforeAnythingIsSent() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=")
            ? (200, #"{"nextPageToken": "next", "items": []}"#, [:]) : nil }
        let google = signedIn(transport)
        do {
            _ = try await google.declineThisAcceptOthers(thursday, iCalUID: "uid@google.com")
            XCTFail("must stop")
        } catch {
            XCTAssertTrue(error is TooManyDates)
        }
        XCTAssertFalse(transport.sent.contains { $0.method == "PATCH" })
        let lookup = try XCTUnwrap(transport.sent.first { $0.url.contains("iCalUID=") })
        XCTAssertTrue(lookup.url.contains("nextPageToken"), "the page token is asked for, or it never comes")
    }

    /// Review, 4: the series has the answer even when its dates can't follow.
    func testAllSaysWhenTheSeriesWentButItsDatesDidNot() async throws {
        let transport = StubTransport()
        transport.answer { $0.method == "PATCH" ? (200, #"{"attendees": [{"self": true, "responseStatus": "declined"}]}"#, [:]) : nil }
        transport.answer { $0.method == "GET" && $0.url.contains("iCalUID=") ? (500, "{}", [:]) : nil }
        let google = signedIn(transport)
        let invitation = Invitation(eventID: "abc123_20270115T080000Z", seriesID: "abc123", selfEmail: "anton@example.com",
                                    answer: .accepted, organizer: nil)
        do {
            _ = try await google.answer(invitation, with: .declined, wholeSeries: true, iCalUID: "uid@google.com")
            XCTFail("must say part went")
        } catch let partly as PartlyAnswered {
            XCTAssertEqual(partly, PartlyAnswered(kept: .declined, missing: .otherDates))
        }
    }
}

