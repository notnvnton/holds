import CryptoKit
import Foundation
import SyncCore
import XCTest
@testable import GoogleCalendar

/// Build 10A.3a: the work calendar read from Google, only compared.
@MainActor
final class WorkWindowTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.window.tests.\(UUID().uuidString)") ?? .standard
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private final class Clock: @unchecked Sendable {
        var date: Date
        init(_ date: Date) { self.date = date }
    }

    private func iso(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: start.addingTimeInterval(offset))
    }

    /// One page with every case the rules care about.
    private func sampleItems() -> String {
        #"""
        {"items": [
          {"id": "meet1", "iCalUID": "u1@google.com", "status": "confirmed", "summary": "Team sync",
           "start": {"dateTime": "\#(iso(3600))"}, "end": {"dateTime": "\#(iso(7200))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "accepted"}]},
          {"id": "allday", "iCalUID": "u2@google.com", "summary": "Holiday",
           "start": {"date": "2027-01-16"}, "end": {"date": "2027-01-17"}, "organizer": {"self": true}},
          {"id": "block1", "iCalUID": "u3", "summary": "Busy 🔒",
           "description": "Placed by Holds<br>holds:v1:home:abc<br>---<br>notes added by a tool",
           "start": {"dateTime": "\#(iso(10800))"}, "end": {"dateTime": "\#(iso(14400))"},
           "organizer": {"self": true}},
          {"id": "copied", "iCalUID": "u4", "summary": "Busy 🔒", "description": "holds:v1:home:zzz",
           "start": {"dateTime": "\#(iso(18000))"}, "end": {"dateTime": "\#(iso(21600))"},
           "organizer": {"self": false}},
          {"id": "invite", "iCalUID": "u5", "summary": "Busy 🔒", "description": "holds:v1:home:yyy",
           "start": {"dateTime": "\#(iso(25200))"}, "end": {"dateTime": "\#(iso(28800))"},
           "organizer": {"self": true}, "attendeesOmitted": true},
          {"id": "series_20270115T100000Z", "iCalUID": "u6", "recurringEventId": "series", "summary": "Busy 🔒",
           "description": "holds:v1:home:xxx",
           "start": {"dateTime": "\#(iso(32400))"}, "end": {"dateTime": "\#(iso(36000))"},
           "organizer": {"self": true}},
          {"id": "declined", "iCalUID": "u7", "summary": "Skipped",
           "start": {"dateTime": "\#(iso(39600))"}, "end": {"dateTime": "\#(iso(43200))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "declined"}]},
          {"id": "gone", "status": "cancelled"}
        ]}
        """#
    }

    /// Kinds of event, answers and ids as the screens need them.
    private func screenItems() -> String {
        #"""
        {"items": [
          {"id": "meet1", "iCalUID": "u1", "summary": "Team sync",
           "start": {"dateTime": "\#(iso(3600))"}, "end": {"dateTime": "\#(iso(7200))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "accepted"}]},
          {"id": "loc", "iCalUID": "u2", "eventType": "workingLocation", "summary": "Home",
           "start": {"date": "2027-01-15"}, "end": {"date": "2027-01-16"}, "organizer": {"self": true}},
          {"id": "block1", "iCalUID": "u3", "summary": "Busy 🔒", "description": "holds:v1:home:abc",
           "start": {"dateTime": "\#(iso(10800))"}, "end": {"dateTime": "\#(iso(14400))"},
           "organizer": {"self": true}},
          {"id": "declined", "iCalUID": "u4", "summary": "Skipped",
           "start": {"dateTime": "\#(iso(18000))"}, "end": {"dateTime": "\#(iso(21600))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "declined"}]},
          {"id": "series_20270115T100000Z", "iCalUID": "u5", "recurringEventId": "series", "summary": "Weekly",
           "start": {"dateTime": "\#(iso(25200))"}, "end": {"dateTime": "\#(iso(28800))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "needsAction"}]}
        ]}
        """#
    }

    func testMeetingsForTheScreens() throws {
        let events = try WorkWindow.page(from: Data(screenItems().utf8)).events
        XCTAssertEqual(events.first { $0.id == "loc" }?.eventType, "workingLocation")
        XCTAssertEqual(events.first { $0.id == "meet1" }?.eventType, "default", "no type means a plain event")
        XCTAssertEqual(WorkWindow.typeCounts(events), "default 4, workingLocation 1")

        let meetings = WorkWindow.meetings(events)
        XCTAssertEqual(meetings.count, 4, "the working location is no meeting")
        let meeting = try XCTUnwrap(meetings.first { $0.externalID == "u1" })
        XCTAssertEqual(meeting.myAnswer, .going)
        XCTAssertNil(meeting.notes, "only blocks keep their notes")
        let block = try XCTUnwrap(meetings.first { $0.externalID == "u3" })
        XCTAssertNotNil(Marker(notes: block.notes))
        XCTAssertNil(block.myAnswer)
        XCTAssertEqual(meetings.first { $0.externalID == "u4" }?.myAnswer, .notGoing, "declined shows, crossed out")
        let occurrence = try XCTUnwrap(meetings.first { $0.externalID == "u5" })
        XCTAssertTrue(occurrence.id.hasPrefix("google:series|"), occurrence.id)
        XCTAssertEqual(occurrence.myAnswer, .notAnswered)
    }

    /// Working locations as Google sends them: home, an office with a name
    /// over two lines, a place of one's own without a name, and one with no
    /// details at all.
    private func placeItems() -> String {
        #"""
        {"items": [
          {"id": "home", "eventType": "workingLocation", "summary": "Home",
           "start": {"date": "2027-01-15"}, "end": {"date": "2027-01-16"}, "organizer": {"self": true},
           "workingLocationProperties": {"type": "homeOffice", "homeOffice": {}}},
          {"id": "office", "eventType": "workingLocation", "summary": "Office",
           "start": {"dateTime": "\#(iso(0))"}, "end": {"dateTime": "\#(iso(10800))"}, "organizer": {"self": true},
           "workingLocationProperties": {"type": "officeLocation", "officeLocation": {"label": "  Main\nbuilding "}}},
          {"id": "cafe", "eventType": "workingLocation", "summary": "Cafe on the corner",
           "start": {"dateTime": "\#(iso(14400))"}, "end": {"dateTime": "\#(iso(21600))"}, "organizer": {"self": true},
           "workingLocationProperties": {"type": "customLocation", "customLocation": {}}},
          {"id": "bare", "eventType": "workingLocation", "summary": "Somewhere",
           "start": {"date": "2027-01-16"}, "end": {"date": "2027-01-17"}, "organizer": {"self": true}},
          {"id": "meet", "summary": "Plan", "start": {"dateTime": "\#(iso(0))"}, "end": {"dateTime": "\#(iso(10800))"},
           "organizer": {"self": false}, "attendees": [{"self": true, "responseStatus": "accepted"}]}
        ]}
        """#
    }

    func testWorkingLocations() throws {
        let events = try WorkWindow.page(from: Data(placeItems().utf8)).events
        let places = WorkWindow.places(events)
        XCTAssertEqual(places.map(\.kind), [.home, .office, .other, .other])
        XCTAssertEqual(places.map(\.name), ["", "Main building", "Cafe on the corner", "Somewhere"],
                       "one line; with no name of its own the place goes by its title")
        XCTAssertEqual(places.map(\.isAllDay), [true, false, false, true])
        XCTAssertEqual(places[0].start, Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 15)),
                       "a place for the whole day starts at local midnight, like an all-day meeting")
        XCTAssertEqual(places[1].start, start)
        XCTAssertNil(events.first { $0.id == "meet" }?.placeKind)
        XCTAssertEqual(WorkWindow.placeCounts(events), "all-day 2, timed 2")
        XCTAssertEqual(WorkWindow.meetings(events).map(\.title), ["Plan"], "a place is drawn above the day, not in the grid")
    }

    func testAWorkingLocationDoesNotHoldTheTime() throws {
        let events = try WorkWindow.page(from: Data(placeItems().utf8)).events
        XCTAssertEqual(WorkWindow.targets(events).map(\.id), ["meet"])
        let cafe = events.filter { $0.id == "cafe" }
        let plan = SyncPlanner.plan(
            sources: [SourceEvent(sourceID: "home", interval: Interval(start: start.addingTimeInterval(14400),
                                                                       end: start.addingTimeInterval(21600)),
                                  title: "Dentist")],
            target: WorkWindow.targets(cafe),
            settings: SyncSettings(visibleSourceIDs: ["home"], windowStart: start.addingTimeInterval(-86400),
                                   windowEnd: start.addingTimeInterval(7 * 86400)),
            makeNonce: { "n1" })
        XCTAssertEqual(plan.create.count, 1, "a place at the same hours as a plan leaves the plan its block")
    }

    func testAllDayMeetingsStayOnTheirDay() throws {
        let body = #"{"items": [{"id": "off", "iCalUID": "u7", "summary": "Offsite", "start": {"date": "2027-01-15"}, "end": {"date": "2027-01-16"}, "organizer": {"self": false}}]}"#
        let events = try WorkWindow.page(from: Data(body.utf8)).events
        let meeting = try XCTUnwrap(WorkWindow.meetings(events).first)
        let calendar = Calendar.current
        XCTAssertEqual(meeting.interval.start, calendar.date(from: DateComponents(year: 2027, month: 1, day: 15)))
        XCTAssertEqual(meeting.interval.end, calendar.date(from: DateComponents(year: 2027, month: 1, day: 16)))
        XCTAssertEqual(WorkWindow.summary(events[0]).start, meeting.interval.start, "the card says the same day")
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(tokyo.dateComponents([.day, .hour], from: WorkWindow.localDay(events[0].start, calendar: tokyo)),
                       DateComponents(day: 15, hour: 0))
    }

    func testPageAndRules() throws {
        let page = try WorkWindow.page(from: Data(sampleItems().utf8))
        XCTAssertEqual(page.events.count, 7, "the cancelled entry is left out")
        XCTAssertNil(page.nextPageToken)
        let meeting = try XCTUnwrap(page.events.first { $0.id == "meet1" })
        XCTAssertEqual(meeting.start, start.addingTimeInterval(3600))
        XCTAssertFalse(meeting.isAllDay)
        XCTAssertTrue(try XCTUnwrap(page.events.first { $0.id == "allday" }).isAllDay)

        let targets = WorkWindow.targets(page.events)
        XCTAssertEqual(targets.count, 6, "a declined meeting does not hold the time")
        XCTAssertNil(targets.first { $0.id == "declined" })
        // Only the event this account organizes, alone and single, is a block.
        let blocks = targets.filter { Marker(notes: $0.notes) != nil }
        XCTAssertEqual(blocks.map(\.id), ["block1"])
        XCTAssertEqual(Marker(notes: blocks.first?.notes)?.nonce, "abc")
        XCTAssertEqual(PlanShape.blockCount(targets), 1)
    }

    func testUnreadableAnswerFailsTheRead() {
        XCTAssertThrowsError(try WorkWindow.page(from: Data("<html>".utf8)))
    }

    func testSameCalendar() {
        let device: Set = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(WorkWindow.sameCalendar(device: device, google: ["a", "b", "c", "d", "x"]), .same)
        XCTAssertEqual(WorkWindow.sameCalendar(device: device, google: ["v", "w", "x", "y", "z"]), .different)
        XCTAssertEqual(WorkWindow.sameCalendar(device: device, google: ["a", "b", "x", "y", "z"]), .unknown)
        XCTAssertEqual(WorkWindow.sameCalendar(device: ["a", "b"], google: ["a", "b"]), .unknown)
    }

    // MARK: Client

    func testWindowReadsEveryPage() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.contains("pageToken=p2") ? (200, #"{"items": []}"#, [:]) : nil }
        transport.answer { _ in (200, #"{"items": [], "nextPageToken": "p2"}"#, [:]) }
        let client = GoogleClient(config: testConfig, transport: transport)
        let read = try await client.windowEvents(accessToken: accessToken, from: start, to: start.addingTimeInterval(86_400))
        XCTAssertEqual(transport.sent.count, 2)
        XCTAssertTrue(read.events.isEmpty)
        let first = try XCTUnwrap(transport.sent.first)
        XCTAssertTrue(first.url.contains("singleEvents=true"))
        XCTAssertTrue(first.url.contains("calendars/primary/events"))
        XCTAssertFalse(first.url.contains(accessToken))
    }

    func testTooManyPagesIsNoRead() async {
        let transport = StubTransport()
        transport.answer { _ in (200, #"{"items": [], "nextPageToken": "more"}"#, [:]) }
        let client = GoogleClient(config: testConfig, transport: transport)
        do {
            _ = try await client.windowEvents(accessToken: accessToken, from: start, to: start.addingTimeInterval(86_400))
            XCTFail("expected tooManyEvents")
        } catch {
            XCTAssertEqual(error as? GoogleError, .tooManyEvents)
        }
        XCTAssertEqual(transport.sent.count, WorkWindow.pageLimit)
    }

    // MARK: Account

    private func signedIn(_ stored: StoredGoogle? = nil, transport: StubTransport, keys: DeviceKeys = .none,
                          clock: Clock) -> (GoogleAccount, MemoryVault) {
        let vault = MemoryVault(stored ?? StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                                       dpopBound: false, lastCheck: start))
        let google = GoogleAccount(config: testConfig, vault: vault, transport: transport, defaults: defaults,
                                   deviceKeys: keys, now: { clock.date })
        return (google, vault)
    }

    func testAKeyThatWontLoadDoesNotEndTheSignInForADay() async throws {
        let transport = StubTransport()
        let clock = Clock(start)
        let stored = StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                  deviceKey: Data([1, 2, 3]), dpopBound: true, lastCheck: nil)
        let (google, vault) = signedIn(stored, transport: transport, keys: softwareKeys, clock: clock)

        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "a@example.com"))
        XCTAssertTrue(transport.sent.isEmpty)
        XCTAssertNotNil(try vault.read()?.refreshToken)

        clock.date = start.addingTimeInterval(GoogleAccount.keyFailureLimit + 1)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .expired(account: "a@example.com"))
    }

    private struct BrokenKey: DPoPKey {
        let publicKeyX963 = P256.Signing.PrivateKey().publicKey.x963Representation
        func sign(_ message: Data) throws -> Data { throw GoogleError.deviceKey }
    }

    func testASigningFailureKeepsTheKeyWhenBindingIsUnknown() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        let broken = DeviceKeys(make: { nil }, load: { _ in BrokenKey() })
        let stored = StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                  deviceKey: Data([9]), dpopBound: nil, lastCheck: nil)
        let (google, vault) = signedIn(stored, transport: transport, keys: broken, clock: Clock(start))

        await google.checkIfDue()
        XCTAssertTrue(transport.sent.isEmpty, "no refresh without the key")
        XCTAssertEqual(try vault.read()?.deviceKey, Data([9]))
        XCTAssertNil(try vault.read()?.dpopBound)
        XCTAssertEqual(google.status, .signedIn(account: "a@example.com"))
    }
}
