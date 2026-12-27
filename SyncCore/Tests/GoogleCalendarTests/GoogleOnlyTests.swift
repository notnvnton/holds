import Foundation
import SyncCore
import XCTest
@testable import GoogleCalendar

/// The work calendar only through the Google sign-in: no device copy to
/// compare with and none to fall back to.
@MainActor
final class GoogleOnlyTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.only.tests.\(UUID().uuidString)") ?? .standard
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private final class Clock: @unchecked Sendable {
        var date: Date
        init(_ date: Date) { self.date = date }
    }

    private func item(_ id: String, hour: Double, title: String = "Busy", nonce: String? = nil, guests: Bool = false,
                      organizerSelf: Bool = true, weekly: Bool = false) -> [String: Any] {
        func iso(_ hours: Double) -> String {
            ISO8601DateFormatter().string(from: start.addingTimeInterval(hours * 3600))
        }
        var item: [String: Any] = [
            "id": id, "iCalUID": "\(id)@example.com", "status": "confirmed", "summary": title, "etag": "\"v-\(id)\"",
            "start": ["dateTime": iso(hour)], "end": ["dateTime": iso(hour + 1)],
            "organizer": ["self": organizerSelf], "reminders": ["useDefault": false],
        ]
        if let nonce { item["description"] = Marker(sourceID: "home", nonce: nonce).notes }
        if guests { item["attendees"] = [["self": true, "responseStatus": "accepted"]] }
        if weekly { item["recurrence"] = ["RRULE:FREQ=WEEKLY"] }
        return item
    }

    private func page(_ items: [[String: Any]]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: ["items": items])) ?? Data()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// One meeting and one block: too few events to compare calendars by.
    private func smallWindow() -> String {
        page([item("meet1", hour: 1, title: "Team sync", guests: true, organizerSelf: false),
              item("block1", hour: 3, nonce: "abc")])
    }

    private func stub(events: @escaping () -> (Int, String)) -> StubTransport {
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.url.contains("eventTypes=workingLocation") ? (200, #"{"items": []}"#, [:]) : nil }
        transport.answer { sent in
            guard sent.method == "GET", sent.url.contains("/calendars/primary/events?") else { return nil }
            let (status, body) = events()
            return (status, body, [:])
        }
        return transport
    }

    private func account(_ transport: StubTransport, clock: Clock? = nil, address: String = "work@example.com",
                         chosen: Bool = true, writes: Bool = true) -> GoogleAccount {
        let clock = clock ?? Clock(start)
        let kept = MemoryVault(StoredGoogle(account: address, refreshToken: refreshToken,
                                            dpopBound: false, lastCheck: start))
        let google = GoogleAccount(config: testConfig, vault: kept, transport: transport, defaults: defaults,
                                   deviceKeys: .none, now: { clock.date })
        google.showsMeetings = true
        google.writesWithoutDevice = writes
        if chosen { XCTAssertTrue(google.useAsWorkCalendar()) }
        return google
    }

    // MARK: Finding the account's calendar on this device

    private func copy(_ id: String, title: String = "Work", events: [String]) -> DeviceCalendar {
        DeviceCalendar(id: id, title: title, externalIDs: Set(events))
    }

    func testFindsTheCopyByItsEvents() {
        let google: Set<String> = ["a", "b", "c", "d"]
        let work = copy("work", events: ["a", "b", "c", "d"])
        let home = copy("home", title: "Home", events: ["x", "y", "z"])
        XCTAssertEqual(WorkWindow.deviceCopy(among: [home, work], google: google, address: "work@example.com"), "work")
        XCTAssertNil(WorkWindow.deviceCopy(among: [home], google: google, address: "work@example.com"))
    }

    func testTheNameDecidesOnlyWhenEventsCannot() {
        let google: Set<String> = ["a", "b", "c", "d"]
        let address = "work@example.com"
        let empty = copy("empty", title: "Work@example.com", events: [])
        XCTAssertEqual(WorkWindow.deviceCopy(among: [empty, copy("family", events: [])], google: google, address: address), "empty")
        let other = copy("other", title: address, events: ["x", "y", "z"])
        XCTAssertNil(WorkWindow.deviceCopy(among: [other], google: google, address: address), "other events, same name")
        let first = copy("first", events: ["a", "b", "c"]), second = copy("second", title: address, events: ["a", "b", "c"])
        XCTAssertEqual(WorkWindow.deviceCopy(among: [first, second], google: google, address: address), "second")
        XCTAssertNil(WorkWindow.deviceCopy(among: [first, copy("third", events: ["a", "b", "c"])], google: google, address: address))
    }

    func testSearchReadsOnceWritesNothingAndLogsNoNames() async {
        let transport = stub { (200, self.smallWindow()) }
        let google = account(transport, chosen: false)
        let found = await google.findWorkCalendar(among: [copy("home", title: "Private name", events: [])],
                                                  from: start, to: start.addingTimeInterval(86_400))
        XCTAssertEqual(found, .onlyInGoogle)
        XCTAssertFalse(google.hasWorkAccount, "looking is not choosing")
        XCTAssertTrue(writes(transport).isEmpty)
        let log = google.log.map(\.text).joined(separator: "\n")
        XCTAssertFalse(log.contains("Private name") || log.contains("work@example.com") || log.contains("Team sync"))
    }

    func testSearchWithoutAnAnswerDecidesNothing() async {
        let google = account(stub { (500, "{}") }, chosen: false)
        let found = await google.findWorkCalendar(among: [], from: start, to: start.addingTimeInterval(86_400))
        XCTAssertEqual(found, .noAnswer)
    }

    private func read(_ google: GoogleAccount, only: Bool = true) async -> RemoteRead {
        await google.readWorkCalendar(from: start, to: start.addingTimeInterval(30 * 86_400),
                                      deviceExternalIDs: [], willWrite: true, only: only)
    }

    private func writes(_ transport: StubTransport) -> [StubTransport.Sent] {
        transport.sent.filter { $0.method != "GET" && !$0.url.hasSuffix("/token") }
    }

    private func plan(_ count: Int) -> SyncPlan {
        let sources = (0..<count).map { index in
            SourceEvent(sourceID: "home",
                        interval: Interval(start: start.addingTimeInterval(Double(100 + index) * 3600),
                                           end: start.addingTimeInterval(Double(100 + index) * 3600 + 1800)),
                        title: "Plan")
        }
        return SyncPlanner.plan(sources: sources, target: [],
                                settings: SyncSettings(visibleSourceIDs: ["home"], windowStart: start,
                                                       windowEnd: start.addingTimeInterval(30 * 86_400)))
    }

    // MARK: Reading

    func testReadsWithoutADeviceCalendarToCompareWith() async {
        let body = smallWindow()
        let google = account(stub { (200, body) })
        guard case .target(let events) = await read(google) else { return XCTFail("expected Google's calendar") }
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(google.blockPath, .google)
        XCTAssertNotNil(google.meetings)
    }

    /// The page as Google sends it, with the calendar's own reminders on top.
    private func remindersPage() -> String {
        var usual = item("usual", hour: 1, title: "Team sync", guests: true, organizerSelf: false)
        usual["reminders"] = ["useDefault": true]
        var own = item("own", hour: 2, title: "Review", guests: true, organizerSelf: false)
        own["reminders"] = ["useDefault": false, "overrides": [["method": "popup", "minutes": 3], ["method": "email", "minutes": 60]]]
        let silent = item("silent", hour: 3, title: "Quiet", guests: true, organizerSelf: false)
        var declined = usual
        declined["id"] = "declined"
        declined["attendees"] = [["self": true, "responseStatus": "declined"]]
        var allDay = usual
        allDay["id"] = "allday"
        allDay["start"] = ["date": "2027-01-16"]
        allDay["end"] = ["date": "2027-01-17"]
        var place = usual
        place["id"] = "place"
        place["eventType"] = "workingLocation"
        var block = item("block1", hour: 5, nonce: "abc")
        block["reminders"] = ["useDefault": true]
        let body: [String: Any] = ["defaultReminders": [["method": "popup", "minutes": 10], ["method": "email", "minutes": 30]],
                                   "items": [usual, own, silent, declined, allDay, place, block]]
        return String(data: (try? JSONSerialization.data(withJSONObject: body)) ?? Data(), encoding: .utf8) ?? ""
    }

    func testReminderTimesComeFromGoogle() async throws {
        let body = remindersPage()
        let transport = stub { (200, body) }
        let google = account(transport)
        var calls = 0
        google.onAlertMeetings = { calls += 1 }
        _ = await read(google)
        let meetings = try XCTUnwrap(google.alertMeetings)
        XCTAssertEqual(meetings.map(\.eventID), ["usual", "own", "silent", "declined"])
        XCTAssertEqual(meetings.map(\.minutes), [[10], [3], [], [10]], "emails are Google's own")
        XCTAssertEqual(meetings.map(\.isDeclined), [false, false, false, true])
        XCTAssertEqual(Set(meetings.map(\.id)).subtracting((google.meetings?.events ?? []).map(\.id)), [])
        _ = await read(google)
        XCTAssertEqual(calls, 1, "a read kept from a moment ago is not a new one")
        let asked = transport.sent.filter { $0.url.contains("defaultReminders") }
        XCTAssertEqual(asked.count, 1, "no request of its own")
    }

    func testAFailedReadKeepsTheMeetingsAndASignOutDropsThem() async {
        let body = remindersPage()
        var failing = false
        let clock = Clock(start)
        let google = account(stub { failing ? (500, "") : (200, body) }, clock: clock)
        var calls = 0
        google.onAlertMeetings = { calls += 1 }
        _ = await read(google)
        failing = true
        clock.date = start.addingTimeInterval(300)
        _ = await read(google)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(google.alertMeetings?.count, 4)
        google.noteNotifications(scheduled: 2, added: 2, removed: 0, failed: 0)
        google.signOut()
        XCTAssertNil(google.alertMeetings)
        let log = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(log.contains("notifications: 2 set, 2 new, 0 removed"), log)
        for secret in ["Team sync", "Review", "Quiet", "usual", "declined"] { XCTAssertFalse(log.contains(secret), secret) }
    }

    func testWithoutTheChoiceNothingChanges() async {
        let body = smallWindow()
        let google = account(stub { (200, body) }, chosen: false)
        guard case .useDevice = await read(google, only: false) else { return XCTFail("expected the device") }
        XCTAssertNil(google.meetings)
    }

    func testNoAnswerNeverMeansTheDevice() async {
        let body = smallWindow()
        var failing = false
        let clock = Clock(start)
        let transport = stub { failing ? (500, "") : (200, body) }
        let google = account(transport, clock: clock)
        _ = await read(google)
        failing = true
        for turn in 1...10 {
            clock.date = start.addingTimeInterval(Double(turn) * 300)
            guard case .skip = await read(google) else { return XCTFail("turn \(turn): expected no pass") }
        }
        XCTAssertEqual(google.blockPath, .notAnswering)
        XCTAssertNotNil(google.meetings, "the last known day stays: there is nothing fresher here")
        XCTAssertTrue(writes(transport).isEmpty)
        let lines = google.log.filter { $0.text.contains("read failed") }.count
        XCTAssertEqual(lines, 1, "a long silence is one line")
    }

    func testTheSettingsKeepNoAddress() {
        let google = account(stub { (200, "") }, address: "Work@Example.com")
        let kept = defaults.string(forKey: GoogleAccount.Keys.workAccount) ?? ""
        XCTAssertFalse(kept.isEmpty)
        XCTAssertFalse(kept.lowercased().contains("example"), kept)
        XCTAssertTrue(google.isWorkAccountSignedIn)
        let again = account(stub { (200, "") }, address: "work@example.com", chosen: false)
        XCTAssertTrue(again.isWorkAccountSignedIn, "the same address in other letters, after a restart")
        XCTAssertEqual(GoogleAccount.fingerprint("a@b.c", salt: "s"), GoogleAccount.fingerprint("A@B.C", salt: "s"))
    }

    func testSignedOutMeansNoPassAndTheChoiceStays() async {
        let body = smallWindow()
        let transport = stub { (200, body) }
        let google = account(transport)
        _ = await read(google)
        google.signOut()
        guard case .skip = await read(google) else { return XCTFail("expected no pass") }
        XCTAssertTrue(google.hasWorkAccount)
        XCTAssertNil(google.meetings)
        let done = await google.applyBlocks(plan(1), blockTitle: "Busy")
        XCTAssertNotNil(done.stopped)
        XCTAssertTrue(writes(transport).isEmpty)
    }

    func testAnotherAccountIsNeitherReadNorWritten() async {
        let body = smallWindow()
        _ = account(stub { (200, body) })
        let transport = stub { (200, body) }
        let other = account(transport, address: "private@example.com", chosen: false)
        XCTAssertTrue(other.hasWorkAccount, "the choice is kept on the device")
        guard case .skip = await read(other) else { return XCTFail("expected no pass") }
        XCTAssertEqual(other.blockPath, .otherAccount)
        let counted = await other.countOwnBlocks(from: start, to: start.addingTimeInterval(86_400))
        XCTAssertNil(counted)
        let removed = await other.removeOwnBlocks(from: start, to: start.addingTimeInterval(86_400))
        XCTAssertFalse(removed.isComplete)
        XCTAssertTrue(transport.sent.filter { $0.url.contains("/calendars/") }.isEmpty)
    }

    func testTheChoiceNeedsAnAddress() {
        let google = account(stub { (200, "") }, address: "Google account", chosen: false)
        XCTAssertFalse(google.useAsWorkCalendar())
        XCTAssertFalse(google.hasWorkAccount)
    }

    // MARK: Writing

    func testWithTheSwitchOffNothingIsWritten() async {
        let body = smallWindow()
        let transport = stub { (200, body) }
        let google = account(transport, writes: false)
        _ = await read(google)
        let done = await google.applyBlocks(plan(2), blockTitle: "Busy")
        XCTAssertNotNil(done.stopped)
        let removed = await google.removeOwnBlocks(from: start, to: start.addingTimeInterval(86_400))
        XCTAssertNotNil(removed.stopped)
        XCTAssertTrue(writes(transport).isEmpty)
    }

    func testTheUsualWayStillWritesWithTheSwitchOff() async {
        let body = page([item("m1", hour: 1, guests: true, organizerSelf: false),
                         item("m2", hour: 2, guests: true, organizerSelf: false),
                         item("m3", hour: 4, guests: true, organizerSelf: false)])
        let transport = stub { (200, body) }
        transport.answer { $0.method == "POST" ? (200, #"{"id": "n"}"#, [:]) : nil }
        let google = account(transport, chosen: false, writes: false)
        _ = await google.readWorkCalendar(from: start, to: start.addingTimeInterval(30 * 86_400),
                                          deviceExternalIDs: ["m1@example.com", "m2@example.com", "m3@example.com"],
                                          willWrite: true)
        let done = await google.applyBlocks(plan(1), blockTitle: "Busy")
        XCTAssertEqual(done.created, 1)
    }

    func testMoreThanOnePassHoldsSaysThereIsMore() async {
        let body = smallWindow()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "POST" ? (200, #"{"id": "n"}"#, [:]) : nil }
        let google = account(transport)
        _ = await read(google)
        let first = await google.applyBlocks(plan(45), blockTitle: "Busy")
        XCTAssertEqual(first.created, GoogleAccount.writesPerPass)
        XCTAssertTrue(first.hasMore)
        _ = await read(google)
        let second = await google.applyBlocks(plan(5), blockTitle: "Busy")
        XCTAssertEqual(second.created, 5)
        XCTAssertFalse(second.hasMore)
    }

    func testSlowDownIsNotMore() async {
        let body = smallWindow()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "POST" ? (429, "", [:]) : nil }
        let google = account(transport)
        _ = await read(google)
        let done = await google.applyBlocks(plan(45), blockTitle: "Busy")
        XCTAssertNotNil(done.stopped)
        XCTAssertFalse(done.hasMore)
    }

    // MARK: Remove all blocks

    private func mixed() -> String {
        page([item("b1", hour: 1, nonce: "n1"),
              item("b2", hour: 900, nonce: "n2"),
              item("guests", hour: 2, nonce: "n3", guests: true),
              item("theirs", hour: 3, nonce: "n4", organizerSelf: false),
              item("series", hour: 4, nonce: "n5", weekly: true),
              item("plain", hour: 5)])
    }

    func testRemovesOnlyOwnBlocks() async throws {
        let body = mixed()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "DELETE" ? (204, "", [:]) : nil }
        let google = account(transport)
        let end = start.addingTimeInterval(400 * 86_400)
        let counted = await google.countOwnBlocks(from: start, to: end)
        XCTAssertEqual(counted, 2)
        let done = await google.removeOwnBlocks(from: start, to: end)
        XCTAssertEqual(done.removed, 2)
        XCTAssertTrue(done.isComplete)
        let deletes = writes(transport)
        XCTAssertEqual(deletes.count, 2)
        XCTAssertTrue(deletes.allSatisfy { $0.url.contains("/events/b1?") || $0.url.contains("/events/b2?") })
        XCTAssertEqual(deletes.first?.headers["If-Match"], "\"v-b1\"")
        let asked = try XCTUnwrap(transport.sent.first { $0.url.contains("singleEvents=false") })
        XCTAssertFalse(asked.url.contains("summary"), "no titles are asked for")
    }

    func testABrokenRemovalSaysHowManyAreLeft() async {
        let body = mixed()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "DELETE" && $0.url.contains("/b1?") ? (204, "", [:]) : nil }
        let google = account(transport)
        let done = await google.removeOwnBlocks(from: start, to: start.addingTimeInterval(400 * 86_400))
        XCTAssertEqual(done.removed, 1)
        XCTAssertEqual(done.left, 1)
        XCTAssertFalse(done.isComplete)
    }

    func testAnUnreadCalendarIsNotAnEmptyOne() async {
        let google = account(stub { (500, "") })
        let done = await google.removeOwnBlocks(from: start, to: start.addingTimeInterval(86_400))
        XCTAssertNil(done.left)
        XCTAssertFalse(done.isComplete)
    }

    func testTheLogHasNoAddressesOrTitles() async {
        let body = smallWindow()
        let transport = stub { (200, body) }
        transport.answer { $0.method == "DELETE" ? (204, "", [:]) : nil }
        let google = account(transport)
        _ = await read(google)
        _ = await google.removeOwnBlocks(from: start, to: start.addingTimeInterval(86_400))
        google.stopUsingAsWorkCalendar()
        let text = google.log.map(\.text).joined(separator: "\n")
        for secret in ["work@example.com", "example.com", "Team sync", "block1", "meet1", "abc", accessToken, refreshToken] {
            XCTAssertFalse(text.contains(secret), secret)
        }
        XCTAssertTrue(text.contains("removed 1, left 0"), text)
    }
}
