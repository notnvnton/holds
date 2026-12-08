import Foundation
import SyncCore
import XCTest
@testable import GoogleCalendar

/// Blocks straight into Google. What is read, what is sent,
/// with which headers, and what is never touched.
@MainActor
final class GoogleBlocksTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.blocks.tests.\(UUID().uuidString)") ?? .standard
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let device: Set<String> = ["u1", "u2", "u3"]

    private final class Clock: @unchecked Sendable {
        var date: Date
        init(_ date: Date) { self.date = date }
    }

    private func iso(_ offset: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: start.addingTimeInterval(offset))
    }

    private func item(_ id: String, uid: String, hour: Double, title: String = "Busy 🔒", notes: String? = nil,
                      organizerSelf: Bool = true, guests: Bool = false, loud: Bool = false,
                      etag: String? = nil) -> [String: Any] {
        var item: [String: Any] = [
            "id": id, "iCalUID": uid, "status": "confirmed", "summary": title,
            "start": ["dateTime": iso(hour * 3600)], "end": ["dateTime": iso(hour * 3600 + 3600)],
            "organizer": ["self": organizerSelf], "reminders": ["useDefault": loud],
        ]
        if let notes { item["description"] = notes }
        if let etag { item["etag"] = etag }
        if guests { item["attendees"] = [["self": true, "responseStatus": "accepted"]] }
        return item
    }

    private func page(_ items: [[String: Any]]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func marker(_ nonce: String) -> String { Marker(sourceID: "home", nonce: nonce).notes }

    /// Two meetings, one own block that still rings, and a block-looking
    /// event this account does not organize.
    private func window() -> String {
        page([
            item("meet1", uid: "u1", hour: 1, title: "Team sync", organizerSelf: false, guests: true),
            item("meet2", uid: "u2", hour: 2, title: "Planning", organizerSelf: false, guests: true),
            item("block1", uid: "u3", hour: 3, notes: marker("abc"), loud: true, etag: "\"e1\""),
            item("copied", uid: "u4", hour: 4, notes: marker("zzz"), organizerSelf: false, etag: "\"e2\""),
        ])
    }

    private func account(_ transport: StubTransport, clock: Clock, signedIn: Bool = true) -> GoogleAccount {
        let vault = MemoryVault(signedIn ? StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                                        dpopBound: false, lastCheck: start) : nil)
        return GoogleAccount(config: testConfig, vault: vault, transport: transport, defaults: defaults,
                             deviceKeys: .none, now: { clock.date })
    }

    private func stub(events: @escaping () -> (Int, String)) -> StubTransport {
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("/calendars/primary/events?") else { return nil }
            let (status, body) = events()
            return (status, body, [:])
        }
        return transport
    }

    private func read(_ google: GoogleAccount, device: Set<String>? = nil, willWrite: Bool = true) async -> RemoteRead {
        await google.readWorkCalendar(from: start, to: start.addingTimeInterval(30 * 86_400),
                                      deviceExternalIDs: device ?? self.device, willWrite: willWrite)
    }

    private func readTargets(_ google: GoogleAccount) async throws -> [TargetEvent] {
        let answer = await read(google)
        return try XCTUnwrap(targets(answer))
    }

    private func targets(_ answer: RemoteRead) -> [TargetEvent]? {
        if case .target(let events) = answer { return events }
        return nil
    }

    // MARK: Reading

    func testNotSignedInUsesTheDevice() async {
        let transport = stub { (200, "") }
        let google = account(transport, clock: Clock(start), signedIn: false)
        guard case .useDevice = await read(google) else { return XCTFail("expected the device") }
        XCTAssertEqual(google.blockPath, .device)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testSameCalendarGoesThroughGoogle() async throws {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        let events = try await readTargets(google)
        XCTAssertEqual(events.count, 4)
        XCTAssertEqual(events.filter { Marker(notes: $0.notes) != nil }.map(\.id), ["block1"],
                       "an event this account does not organize is never a block")
        XCTAssertEqual(google.blockPath, .google)
    }

    func testPlanOnlyDoesNotSayBlocksGoThroughGoogle() async {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        _ = await read(google, willWrite: false)
        XCTAssertEqual(google.blockPath, .device)
    }

    func testAnotherAccountUsesTheDevice() async {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        guard case .useDevice = await read(google, device: ["x1", "x2", "x3"]) else { return XCTFail("expected the device") }
        XCTAssertEqual(google.blockPath, .otherAccount)
    }

    func testFailedReadsSkipThenTheDeviceTakesOver() async throws {
        let body = window()
        var failing = true
        let clock = Clock(start)
        let google = account(stub { failing ? (500, "") : (200, body) }, clock: clock)
        for _ in 1..<GoogleAccount.failuresBeforeDevice {
            guard case .skip = await read(google) else { return XCTFail("expected no pass") }
            XCTAssertEqual(google.blockPath, .device)
        }
        guard case .useDevice = await read(google) else { return XCTFail("expected the device") }
        XCTAssertEqual(google.blockPath, .notAnswering)

        failing = false
        let back = await read(google)
        XCTAssertNotNil(targets(back))
        XCTAssertEqual(google.blockPath, .google)
    }

    func testReadsGoogleOnceAMinuteAndAfterEveryWrite() async throws {
        let body = window()
        let clock = Clock(start)
        let transport = stub { (200, body) }
        transport.answer { $0.method == "PATCH" ? (200, #"{"id": "block1"}"#, [:]) : nil }
        let google = account(transport, clock: clock)
        let reads = {
            transport.sent.filter { $0.method == "GET" && $0.url.contains("/events?") && !$0.url.contains("eventTypes=") }.count
        }

        _ = await read(google)
        clock.date = start.addingTimeInterval(3)
        _ = await google.readWorkCalendar(from: start, to: start.addingTimeInterval(30 * 86_400),
                                          deviceExternalIDs: device, willWrite: true, fresh: true)
        XCTAssertEqual(reads(), 1, "a read seconds old counts as fresh")
        clock.date = start.addingTimeInterval(30)
        _ = await read(google)
        XCTAssertEqual(reads(), 1, "within a minute the kept read serves a plan")
        _ = await google.readWorkCalendar(from: start, to: start.addingTimeInterval(30 * 86_400),
                                          deviceExternalIDs: device, willWrite: true, fresh: true)
        XCTAssertEqual(reads(), 2, "before a write Google is read again")

        _ = await google.applyBlocks(SyncPlan(), blockTitle: "Busy 🔒")  // takes the reminder off block1
        _ = await read(google)
        XCTAssertEqual(reads(), 3, "a write drops the kept read")
    }

    // MARK: Meetings for the screens

    func testReadsFromTheStartOfTodayButPlansOnlyAhead() async throws {
        let body = page([
            item("early", uid: "u0", hour: -2, notes: marker("old"), etag: "\"e0\""),
            item("meet1", uid: "u1", hour: 1, title: "Team sync", organizerSelf: false, guests: true),
            item("meet2", uid: "u2", hour: 2, title: "Planning", organizerSelf: false, guests: true),
            item("block1", uid: "u3", hour: 3, notes: marker("abc"), etag: "\"e1\""),
        ])
        let transport = stub { (200, body) }
        let google = account(transport, clock: Clock(start))
        google.showsMeetings = true
        let events = try await readTargets(google)
        XCTAssertFalse(events.contains { $0.id == "early" }, "a block that ended before the pass is not the planner's")
        XCTAssertEqual(events.count, 3)
        let meetings = try XCTUnwrap(google.meetings)
        XCTAssertTrue(meetings.events.contains { $0.externalID == "u0" }, "the screens get the whole day")
        let dayStart = Calendar.current.startOfDay(for: start)
        XCTAssertEqual(meetings.start, dayStart)
        let sent = try XCTUnwrap(transport.sent.first { $0.url.contains("/events?") })
        let timeMin = URLComponents(string: sent.url)?.queryItems?.first { $0.name == "timeMin" }?.value
        XCTAssertEqual(timeMin, Invitation.rfc3339(dayStart))
    }

    /// The month before today comes from a second, small read: working
    /// locations only, once a day, joined to the window's own places.
    func testPastPlacesAreReadOnceADay() async throws {
        let dayStart = Calendar.current.startOfDay(for: start)
        func day(_ offset: Int) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: dayStart.addingTimeInterval(Double(offset) * 86_400 + 3600))
        }
        let past = #"{"items": [{"id": "p1", "eventType": "workingLocation", "summary": "Main office", "start": {"date": "\#(day(-1))"}, "end": {"date": "\#(day(0))"}, "workingLocationProperties": {"type": "officeLocation", "officeLocation": {"label": "Main office"}}}, {"id": "m1", "summary": "Not a place", "start": {"date": "\#(day(-1))"}, "end": {"date": "\#(day(0))"}}]}"#
        let body = window()
        // The next day's window holds the same meetings a day later, so it
        // is still the same calendar.
        let nextDay = page([
            item("meet1", uid: "u1", hour: 27, title: "Team sync", organizerSelf: false, guests: true),
            item("meet2", uid: "u2", hour: 28, title: "Planning", organizerSelf: false, guests: true),
            item("block1", uid: "u3", hour: 29, notes: marker("abc"), etag: "\"e1\""),
        ])
        let clock = Clock(start)
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.method == "GET" && $0.url.contains("eventTypes=workingLocation") ? (200, past, [:]) : nil }
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("/calendars/primary/events?") else { return nil }
            return (200, clock.date > self.start.addingTimeInterval(86_400) ? nextDay : body, [:])
        }
        let google = account(transport, clock: clock)
        google.showsMeetings = true
        let pastReads = { transport.sent.filter { $0.url.contains("eventTypes=workingLocation") } }

        _ = await read(google)
        let places = try XCTUnwrap(google.meetings).places
        XCTAssertEqual(places.map(\.name), ["Main office"], "only the working location, from the day before")
        let asked = try XCTUnwrap(pastReads().first)
        let query = URLComponents(string: asked.url)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "timeMax" }?.value, Invitation.rfc3339(dayStart))
        XCTAssertFalse(asked.url.contains("description"), "no meeting notes in the past read")

        clock.date = start.addingTimeInterval(2 * 3600)
        _ = await read(google)
        XCTAssertEqual(pastReads().count, 1, "once a day")

        clock.date = start.addingTimeInterval(26 * 3600)
        _ = await google.readWorkCalendar(from: clock.date, to: clock.date.addingTimeInterval(30 * 86_400),
                                          deviceExternalIDs: device, willWrite: true)
        XCTAssertEqual(pastReads().count, 2, "a new day reads again")
        let log = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(log.contains("past places: 1"), log)
        XCTAssertFalse(log.contains("Main office"), "names never go into the log")
    }

    func testAFailedPastReadWaitsAnHour() async {
        let body = window()
        let clock = Clock(start)
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.url.contains("eventTypes=workingLocation") ? (500, "{}", [:]) : nil }
        transport.answer { $0.method == "GET" && $0.url.contains("/calendars/primary/events?") ? (200, body, [:]) : nil }
        let google = account(transport, clock: clock)
        google.showsMeetings = true
        let pastReads = { transport.sent.filter { $0.url.contains("eventTypes=workingLocation") }.count }
        guard case .target = await read(google) else { return XCTFail("the pass still goes through Google") }
        clock.date = start.addingTimeInterval(120)
        _ = await read(google)
        XCTAssertEqual(pastReads(), 1, "not on every pass")
        clock.date = start.addingTimeInterval(3700)
        _ = await read(google)
        XCTAssertEqual(pastReads(), 2)
    }

    func testMeetingsStayOffWhenTurnedOff() async {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        google.showsMeetings = false
        _ = await read(google)
        XCTAssertNil(google.meetings)
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("kinds: default 4"), text)
    }

    func testMeetingsGoWithTheSignInAndWithAnotherCalendar() async {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        google.showsMeetings = true
        var told = 0
        google.onMeetings = { told += 1 }
        _ = await read(google)
        XCTAssertNotNil(google.meetings)
        _ = await read(google)
        XCTAssertEqual(told, 1, "the same read is not told twice")
        _ = await google.readWorkCalendar(from: start, to: start.addingTimeInterval(31 * 86_400),
                                          deviceExternalIDs: device, willWrite: true)
        XCTAssertEqual(told, 1, "the end moving with the clock is not news")
        google.signOut()
        XCTAssertNil(google.meetings)
        XCTAssertEqual(told, 2)

        let other = account(stub { (200, body) }, clock: Clock(start))
        other.showsMeetings = true
        _ = await read(other, device: ["x1", "x2", "x3"])
        XCTAssertNil(other.meetings, "another account's meetings never stand in for the work calendar")
    }

    func testMeetingCardFromTheReadThenFromGoogle() async throws {
        let body = window()
        let transport = stub { (200, body) }
        transport.answer { sent in
            guard sent.url.contains("/calendars/primary/events/meet1?") else { return nil }
            return (200, #"{"summary": "Team sync", "location": "Room 4", "start": {"dateTime": "2027-01-04T10:00:00Z"}, "end": {"dateTime": "2027-01-04T11:00:00Z"}, "organizer": {"displayName": "Mark"}}"#, [:])
        }
        let google = account(transport, clock: Clock(start))
        google.showsMeetings = true
        _ = await read(google)
        let id = try XCTUnwrap(google.meetings?.events.first { $0.externalID == "u1" }?.id)

        let first = try XCTUnwrap(google.meetingSummary(id: id))
        XCTAssertEqual(first.title, "Team sync")
        XCTAssertNil(first.location, "the list has no place: it comes with the full read")

        let full = await google.meetingDetails(id: id)
        XCTAssertEqual(full?.location, "Room 4")
        XCTAssertEqual(full?.organizerName, "Mark")
        let asked = try XCTUnwrap(transport.sent.last)
        XCTAssertTrue(asked.url.contains("maxAttendees=100"), asked.url)

        XCTAssertNil(google.meetingSummary(id: "E1|0"), "a device id never goes to Google")
        let before = transport.sent.count
        let unknown = await google.meetingDetails(id: "google:nothing|0")
        XCTAssertNil(unknown)
        XCTAssertEqual(transport.sent.count, before)
        let log = google.log.map(\.text).joined(separator: "\n")
        XCTAssertFalse(log.contains("Team sync") || log.contains("Room 4") || log.contains("meet1"), log)
    }

    func testMeetingCardNotReadSaysOnlyWhy() async throws {
        let body = window()
        let transport = stub { (200, body) }
        transport.answer { $0.url.contains("/events/meet1?") ? (200, "<html>", [:]) : nil }
        let google = account(transport, clock: Clock(start))
        google.showsMeetings = true
        _ = await read(google)
        let id = try XCTUnwrap(google.meetings?.events.first { $0.externalID == "u1" }?.id)
        let full = await google.meetingDetails(id: id)
        XCTAssertNil(full)
        let line = try XCTUnwrap(google.log.last?.text)
        XCTAssertEqual(line, "Google: meeting details not read (HTTP 200)", "an answer Holds can't read is not 'gone'")
    }

    // MARK: Writing

    func testWritesOnlyOwnBlocksWithTheirVersion() async throws {
        let body = window()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "DELETE" ? (204, "", [:]) : nil }
        transport.answer { $0.method == "POST" ? (200, #"{"id": "new1"}"#, [:]) : nil }
        transport.answer { $0.method == "PATCH" ? (200, #"{"id": "x"}"#, [:]) : nil }
        let google = account(transport, clock: Clock(start))
        let events = try await readTargets(google)

        // A new personal plan at 06:00; block1 at 03:00 has no plan any more.
        let settings = SyncSettings(visibleSourceIDs: ["home"], windowStart: start,
                                    windowEnd: start.addingTimeInterval(30 * 86_400))
        let plan6 = Interval(start: start.addingTimeInterval(6 * 3600), end: start.addingTimeInterval(7 * 3600))
        var plan = SyncPlanner.plan(sources: [SourceEvent(sourceID: "home", interval: plan6, title: "Doctor")],
                                    target: events, settings: settings)
        XCTAssertEqual(plan.deleteIDs, ["block1"])
        plan.deleteIDs += ["copied", "meet1"]

        let done = await google.applyBlocks(plan, blockTitle: "Busy 🔒")
        XCTAssertEqual(done.deleted, 1)
        XCTAssertEqual(done.created, 1)
        XCTAssertEqual(done.skipped, 2, "not Holds' own: left alone")
        XCTAssertNil(done.stopped)
        XCTAssertEqual(done.createdIntervals, [plan6])

        let writes = transport.sent.filter { $0.method != "GET" && !$0.url.hasSuffix("/token") }
        XCTAssertEqual(writes.map(\.method), ["DELETE", "POST"], "block1 is deleted, so its reminder is not touched")
        let delete = try XCTUnwrap(writes.first)
        XCTAssertTrue(delete.url.contains("/calendars/primary/events/block1?"))
        XCTAssertEqual(delete.headers["If-Match"], "\"e1\"")
        let insert = try XCTUnwrap(writes.last)
        XCTAssertTrue(insert.url.contains("sendUpdates=none"))
        let sentBody = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(insert.body.utf8)) as? [String: Any])
        XCTAssertEqual((sentBody["reminders"] as? [String: Any])?["useDefault"] as? Bool, false)
        XCTAssertNil(sentBody["attendees"])
        XCTAssertNil(sentBody["visibility"])
        XCTAssertEqual(sentBody["summary"] as? String, "Busy 🔒")
        XCTAssertTrue((sentBody["description"] as? String)?.contains("holds:v1:home:") == true)
        XCTAssertTrue(transport.sent.allSatisfy { $0.url.hasPrefix("https://www.googleapis.com/calendar/v3/calendars/primary/")
            || $0.url.hasSuffix("/token") })
    }

    func testRenameKeepsTheBlockSilentAndQuietsALoudOneOnce() async throws {
        let body = page([
            item("meet1", uid: "u1", hour: 1, organizerSelf: false, guests: true),
            item("meet2", uid: "u2", hour: 2, organizerSelf: false, guests: true),
            item("block1", uid: "u3", hour: 3, title: "Old name", notes: marker("abc"), etag: "\"e1\""),
            item("block2", uid: "u5", hour: 5, notes: marker("def"), loud: true, etag: "\"e5\""),
        ])
        let transport = stub { (200, body) }
        transport.answer { $0.method == "PATCH" ? (200, #"{"id": "x"}"#, [:]) : nil }
        let clock = Clock(start)
        let google = account(transport, clock: clock)
        _ = await read(google)
        var plan = SyncPlan()
        plan.renameIDs = ["block1"]

        let done = await google.applyBlocks(plan, blockTitle: "Busy 🔒")
        XCTAssertEqual(done.renamed, 1)
        XCTAssertEqual(done.silenced, 1)
        let patches = transport.sent.filter { $0.method == "PATCH" }
        XCTAssertEqual(patches.count, 2)
        let rename = try XCTUnwrap(patches.first { $0.url.contains("/events/block1?") })
        XCTAssertEqual(rename.headers["If-Match"], "\"e1\"")
        let renameBody = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rename.body.utf8)) as? [String: Any])
        XCTAssertEqual(renameBody["summary"] as? String, "Busy 🔒")
        XCTAssertEqual((renameBody["reminders"] as? [String: Any])?["useDefault"] as? Bool, false)
        let quiet = try XCTUnwrap(patches.first { $0.url.contains("/events/block2?") })
        let quietBody = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(quiet.body.utf8)) as? [String: Any])
        XCTAssertNil(quietBody["summary"], "only the reminder changes")

        // Google still says block2 rings: Holds does not ask again in this launch.
        clock.date = start.addingTimeInterval(120)
        _ = await read(google)
        _ = await google.applyBlocks(SyncPlan(), blockTitle: "Busy 🔒")
        XCTAssertEqual(transport.sent.filter { $0.method == "PATCH" }.count, 2)
    }

    func testChangedMeanwhileWaitsGoneCountsSlowDownStops() async throws {
        let body = page([
            item("meet1", uid: "u1", hour: 1, organizerSelf: false, guests: true),
            item("b1", uid: "u2", hour: 2, notes: marker("a1"), etag: "\"v1\""),
            item("b2", uid: "u3", hour: 3, notes: marker("a2"), etag: "\"v2\""),
        ])
        let transport = stub { (200, body) }
        transport.answer { $0.method == "DELETE" && $0.url.contains("/b1?") ? (412, "", [:]) : nil }
        transport.answer { $0.method == "DELETE" && $0.url.contains("/b2?") ? (410, "", [:]) : nil }
        transport.answer { $0.method == "POST" ? (429, "", [:]) : nil }
        let google = account(transport, clock: Clock(start))
        let events = try await readTargets(google)

        let settings = SyncSettings(visibleSourceIDs: ["home"], windowStart: start,
                                    windowEnd: start.addingTimeInterval(30 * 86_400))
        let wanted = (6...7).map { hour in
            SourceEvent(sourceID: "home", interval: Interval(start: start.addingTimeInterval(Double(hour) * 3600),
                                                             end: start.addingTimeInterval(Double(hour) * 3600 + 1800)),
                        title: "Plan")
        }
        let plan = SyncPlanner.plan(sources: wanted, target: events, settings: settings)
        XCTAssertEqual(Set(plan.deleteIDs), ["b1", "b2"])
        XCTAssertEqual(plan.create.count, 2)

        let done = await google.applyBlocks(plan, blockTitle: "Busy 🔒")
        XCTAssertEqual(done.skipped, 1, "412: changed since the read, left for the next pass")
        XCTAssertEqual(done.deleted, 1, "410: already gone counts as done")
        XCTAssertEqual(done.created, 0)
        XCTAssertEqual(done.stopped, "Google asked Holds to slow down")
        XCTAssertEqual(transport.sent.filter { $0.method == "POST" && !$0.url.hasSuffix("/token") }.count, 1, "nothing more after the first 429")
    }

    func testAtMostFortyWritesInOnePass() async throws {
        let body = window()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "POST" ? (200, #"{"id": "n"}"#, [:]) : nil }
        transport.answer { $0.method == "PATCH" ? (200, #"{"id": "n"}"#, [:]) : nil }
        let google = account(transport, clock: Clock(start))
        let events = try await readTargets(google)
        let settings = SyncSettings(visibleSourceIDs: ["home"], windowStart: start,
                                    windowEnd: start.addingTimeInterval(30 * 86_400))
        let many = (0..<45).map { index in
            SourceEvent(sourceID: "home", interval: Interval(start: start.addingTimeInterval(Double(100 + index) * 3600),
                                                             end: start.addingTimeInterval(Double(100 + index) * 3600 + 1800)),
                        title: "Plan")
        } + [SourceEvent(sourceID: "home", interval: Interval(start: start.addingTimeInterval(3 * 3600),
                                                               end: start.addingTimeInterval(4 * 3600)), title: "Keep")]
        let plan = SyncPlanner.plan(sources: many, target: events, settings: settings)
        XCTAssertEqual(plan.create.count, 45)

        let done = await google.applyBlocks(plan, blockTitle: "Busy 🔒")
        XCTAssertEqual(done.created, GoogleAccount.writesPerPass)
        XCTAssertNotNil(done.stopped)
        XCTAssertEqual(transport.sent.filter { $0.method == "POST" && !$0.url.hasSuffix("/token") }.count, GoogleAccount.writesPerPass)
    }

    func testNoWriteWithoutAFreshRead() async {
        let google = account(stub { (200, "") }, clock: Clock(start))
        let done = await google.applyBlocks(SyncPlan(), blockTitle: "Busy 🔒")
        XCTAssertEqual(done.stopped, "no fresh read of Google")
    }

    func testTheLogHasNoTitlesIDsOrTokens() async throws {
        let body = window()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "PATCH" ? (412, "", [:]) : nil }
        let google = account(transport, clock: Clock(start))
        _ = await read(google)
        _ = await google.applyBlocks(SyncPlan(), blockTitle: "Busy 🔒")
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("read: 4 events, blocks 1, same calendar"), text)
        XCTAssertTrue(text.contains("blocks go straight into Google"), text)
        for secret in ["Team sync", "Planning", "block1", "meet1", "u1", "abc", "e1", accessToken, refreshToken] {
            XCTAssertFalse(text.contains(secret), secret)
        }
    }

    func testSignOutGoesBackToTheDevice() async {
        let body = window()
        let google = account(stub { (200, body) }, clock: Clock(start))
        _ = await read(google)
        XCTAssertEqual(google.blockPath, .google)
        google.signOut()
        XCTAssertEqual(google.blockPath, .device)
        let done = await google.applyBlocks(SyncPlan(), blockTitle: "Busy 🔒")
        XCTAssertNotNil(done.stopped)
    }
}
