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

    func testCheckComparesAndLogsOnlyNumbersOncePerMinute() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(refresh: false), [:]) : nil }
        let items = sampleItems()
        transport.answer { $0.url.contains("/calendars/primary/events") ? (200, items, [:]) : nil }
        let clock = Clock(start)
        let (google, _) = signedIn(transport: transport, clock: clock)

        let settings = SyncSettings(visibleSourceIDs: ["home"], windowStart: start,
                                    windowEnd: start.addingTimeInterval(30 * 86_400))
        let plan = Interval(start: start.addingTimeInterval(10800), end: start.addingTimeInterval(14400))
        let sources = [SourceEvent(sourceID: "home", interval: plan, title: "Doctor")]
        let deviceTarget = [TargetEvent(id: "dev|1", interval: plan, title: "Busy 🔒",
                                        notes: Marker(sourceID: "home", nonce: "abc").notes)]
        let devicePlan = SyncPlanner.plan(sources: sources, target: deviceTarget, settings: settings)

        await google.checkWorkWindow(sources: sources, settings: settings, devicePlan: devicePlan,
                                     deviceTarget: deviceTarget, deviceExternalIDs: ["u1@google.com", "u3", "u4", "u5"])
        let line = try XCTUnwrap(google.log.last?.text)
        XCTAssertTrue(line.hasPrefix("Google: check: 7 events, "), line)
        XCTAssertTrue(line.hasSuffix(" KB, same calendar, blocks 1 (device 1), plan in sync, same as device"), line)
        for secret in ["Team sync", "Doctor", "meet1", "u1@google.com", "abc", accessToken] {
            XCTAssertFalse(line.contains(secret), secret)
        }

        // A second pass within the minute does not read Google again.
        clock.date = start.addingTimeInterval(30)
        await google.checkWorkWindow(sources: sources, settings: settings, devicePlan: devicePlan,
                                     deviceTarget: deviceTarget, deviceExternalIDs: [])
        XCTAssertEqual(transport.sent.filter { $0.url.contains("/events") }.count, 1)
        clock.date = start.addingTimeInterval(61)
        await google.checkWorkWindow(sources: sources, settings: settings, devicePlan: devicePlan,
                                     deviceTarget: deviceTarget, deviceExternalIDs: [])
        XCTAssertEqual(transport.sent.filter { $0.url.contains("/events") }.count, 2)
        // The check wrote nothing to Google.
        XCTAssertTrue(transport.sent.allSatisfy { $0.method == "GET" || $0.url.hasSuffix("/token") })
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
