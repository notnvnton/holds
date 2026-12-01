import Foundation
import XCTest
@testable import GoogleCalendar

/// The address under Google in Settings (10A.2): read from "self" on the
/// account's own events, never a new scope or a new sign-in.
@MainActor
final class AccountAddressTests: XCTestCase {
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.google.address.\(UUID().uuidString)") ?? .standard
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func account(vault: MemoryVault, transport: StubTransport) -> GoogleAccount {
        let now = clock
        return GoogleAccount(config: testConfig, vault: vault, transport: transport, defaults: defaults,
                             deviceKeys: .none, now: { now })
    }

    private func pick(_ json: String) -> String { AccountAddress.pick(from: Data(json.utf8)) }

    private static let ownEvents = #"""
    {"summary": "Work Calendar", "items": [
      {"creator": {"email": "boss@example.com"}, "organizer": {"email": "boss@example.com"},
       "attendees": [{"email": "anton@example.com", "self": true}]},
      {"creator": {"email": "anton@example.com", "self": true}, "organizer": {"email": "anton@example.com", "self": true}}
    ]}
    """#

    private static let noOwnEvents = #"{"summary": "Work Calendar", "items": [{"creator": {"email": "boss@example.com"}}]}"#

    // MARK: Picking

    func testCreatorMarkedSelfWins() {
        XCTAssertEqual(pick(Self.ownEvents), "anton@example.com")
    }

    func testOrganizerThenGuestWhenNoCreatorIsSelf() {
        XCTAssertEqual(pick(#"{"items": [{"creator": {"email": "x@example.com"}, "organizer": {"email": "me@example.com", "self": true}}]}"#),
                       "me@example.com")
        XCTAssertEqual(pick(#"{"items": [{"organizer": {"email": "x@example.com"}, "attendees": [{"email": "me@example.com", "self": true}]}]}"#),
                       "me@example.com")
    }

    func testOtherPeopleAreNeverShown() {
        XCTAssertEqual(pick(Self.noOwnEvents), "Work Calendar")
    }

    func testCalendarNameThenFallback() {
        XCTAssertEqual(pick(#"{"summary": "  Work  ", "items": []}"#), "Work")
        XCTAssertEqual(pick(#"{"items": []}"#), AccountAddress.fallback)
        XCTAssertEqual(pick("not json"), AccountAddress.fallback)
    }

    func testOnlyRealAddressesCount() {
        for bad in ["", "anton", "@example.com", "a@b@example.com", "a b@example.com", "a@localhost", "a@example.com\u{0007}"] {
            XCTAssertNil(AccountAddress.clean(bad), bad)
        }
        XCTAssertEqual(AccountAddress.clean(" a.hodge@example.com "), "a.hodge@example.com")
        let json = #"{"summary": "Work Calendar", "items": [{"creator": {"email": "not an address", "self": true}}]}"#
        XCTAssertEqual(pick(json), "Work Calendar")
    }

    // MARK: Requests

    func testSignInShowsTheAddressAndAsksForNoTitles() async throws {
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") && $0.form["grant_type"] == "authorization_code" ? (200, tokenBody(), [:]) : nil }
        transport.answer { $0.url.contains("/calendars/primary/events") ? (200, Self.ownEvents, [:]) : nil }
        let google = account(vault: MemoryVault(), transport: transport)
        await google.signIn(window: { url, scheme in
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: "\(scheme):/oauthredirect?state=\(state)&code=4/c&scope=x")!
        })
        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))

        let request = try XCTUnwrap(transport.sent.last { $0.url.contains("/calendars/primary/events") })
        let items = URLComponents(string: request.url)?.queryItems ?? []
        let fields = try XCTUnwrap(items.first { $0.name == "fields" }?.value)
        XCTAssertEqual(fields, "summary,items(creator(email,self),organizer(email,self),attendees(email,self))")
        XCTAssertEqual(items.first { $0.name == "maxAttendees" }?.value, "1")
        XCTAssertEqual(request.method, "GET")
        XCTAssertFalse(request.url.contains(accessToken))
    }

    // MARK: Devices signed in before this build

    private func signedInEarlier(as name: String) -> MemoryVault {
        MemoryVault(StoredGoogle(account: name, refreshToken: refreshToken, deviceKey: nil, dpopBound: false, lastCheck: nil))
    }

    private func refreshWorks(_ transport: StubTransport, events: String) {
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.url.contains("/calendars/primary/events") ? (200, events, [:]) : nil }
    }

    func testTheCheckReplacesTheCalendarNameAndKeepsTheAddressOutOfTheLog() async throws {
        let vault = signedInEarlier(as: "Work Calendar")
        let transport = StubTransport()
        refreshWorks(transport, events: Self.ownEvents)
        let google = account(vault: vault, transport: transport)
        XCTAssertEqual(google.status, .signedIn(account: "Work Calendar"))

        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        let stored = try XCTUnwrap(try vault.read())
        XCTAssertEqual(stored.account, "anton@example.com")
        XCTAssertEqual(stored.refreshToken, refreshToken)
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("account address updated"))
        XCTAssertFalse(text.contains("@"), "no address in the log")
        XCTAssertFalse(text.contains("Work Calendar"), "no calendar name in the log")
    }

    func testAnAddressNeverGivesWayToACalendarName() async throws {
        let vault = signedInEarlier(as: "anton@example.com")
        let transport = StubTransport()
        refreshWorks(transport, events: Self.noOwnEvents)
        let google = account(vault: vault, transport: transport)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        XCTAssertEqual(try vault.read()?.account, "anton@example.com")
    }

    func testNoAnswerForTheAddressKeepsTheSignIn() async throws {
        let vault = signedInEarlier(as: "Work Calendar")
        let transport = StubTransport()
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.url.contains("/calendars/primary/events") ? (503, "{}", [:]) : nil }
        let google = account(vault: vault, transport: transport)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "Work Calendar"))
        XCTAssertNotNil(try vault.read()?.lastCheck, "the check itself still counts")
        XCTAssertTrue(google.log.contains { $0.text.contains("account address not read") })
    }
}
