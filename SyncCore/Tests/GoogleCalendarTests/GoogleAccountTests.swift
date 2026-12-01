import CryptoKit
import Foundation
import XCTest
@testable import GoogleCalendar

/// Answers in place of Google and keeps every request it was given.
final class StubTransport: GoogleTransport, @unchecked Sendable {
    struct Sent {
        let url: String
        let body: String
        let headers: [String: String]
        var method: String = "GET"
        var hasProof: Bool { headers["DPoP"] != nil }
        var form: [String: String] {
            Dictionary(uniqueKeysWithValues: body.split(separator: "&").compactMap { pair -> (String, String)? in
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { return nil }
                return (parts[0], parts[1].removingPercentEncoding ?? parts[1])
            })
        }
    }

    private let lock = NSLock()
    private var answers: [(Sent) -> (Int, String, [String: String])?] = []
    private(set) var sent: [Sent] = []

    /// Answers are tried in order; the first that returns non-nil is used.
    func answer(_ rule: @escaping (Sent) -> (Int, String, [String: String])?) {
        lock.withLock { answers.append(rule) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let sent = Sent(url: request.url?.absoluteString ?? "",
                        body: String(data: request.httpBody ?? Data(), encoding: .utf8) ?? "",
                        headers: request.allHTTPHeaderFields ?? [:],
                        method: request.httpMethod ?? "GET")
        let reply: (Int, String, [String: String])? = lock.withLock {
            self.sent.append(sent)
            for rule in answers { if let reply = rule(sent) { return reply } }
            return nil
        }
        guard let (status, body, headers) = reply else { throw GoogleError.network }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        return (Data(body.utf8), response)
    }
}

let accessToken = "ya29.test-access-token-123"
let refreshToken = "1//test-refresh-token-456"
let authCode = "4/test-authorization-code-789"

func tokenBody(refresh: Bool = true, scope: String = AuthRequest.scope) -> String {
    let refreshPart = refresh ? #", "refresh_token": "\#(refreshToken)""# : ""
    return #"{"access_token": "\#(accessToken)", "expires_in": 3599, "scope": "\#(scope)", "token_type": "Bearer"\#(refreshPart)}"#
}

/// Google's page, done: returns to Holds with the same state and a code.
private func googleSaysYes(_ url: URL, _ scheme: String) async throws -> URL {
    let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
    return URL(string: "\(scheme):/oauthredirect?state=\(state)&code=\(authCode)&scope=x")!
}

let softwareKeys = DeviceKeys(
    make: {
        let key = SoftwareDPoPKey()
        return (key, key.privateKey.rawRepresentation)
    },
    load: { data in (try? P256.Signing.PrivateKey(rawRepresentation: data)).map { SoftwareDPoPKey(privateKey: $0) } }
)

@MainActor
final class GoogleAccountTests: XCTestCase {
    /// A fresh store for each test, so no setting leaks from one to the next.
    private lazy var defaults: UserDefaults = UserDefaults(suiteName: "holds.google.tests.\(UUID().uuidString)") ?? .standard
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)

    private func account(vault: MemoryVault, transport: StubTransport, keys: DeviceKeys = .none,
                         config: GoogleClientConfig? = testConfig) -> GoogleAccount {
        let now = clock
        return GoogleAccount(config: config, vault: vault, transport: transport, defaults: defaults,
                             deviceKeys: keys, now: { now })
    }

    private func googleWorks(_ transport: StubTransport, calendarName: String = "anton@example.com") {
        transport.answer { $0.url.hasSuffix("/token") && $0.form["grant_type"] == "authorization_code" ? (200, tokenBody(), [:]) : nil }
        transport.answer { $0.url.contains("/calendars/primary/events") ? (200, #"{"summary": "\#(calendarName)"}"#, [:]) : nil }
    }

    func testNoClientFileMeansNoSignInAndNoRequests() async {
        let transport = StubTransport()
        let google = account(vault: MemoryVault(), transport: transport, config: nil)
        XCTAssertEqual(google.status, .unavailable)
        XCTAssertFalse(google.isAvailable)
        await google.signIn(window: googleSaysYes)
        XCTAssertTrue(transport.sent.isEmpty)
    }

    func testSignInKeepsTheRefreshTokenOnlyInTheVault() async throws {
        let vault = MemoryVault()
        let transport = StubTransport()
        googleWorks(transport)
        let google = account(vault: vault, transport: transport)
        await google.signIn(window: googleSaysYes)

        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        XCTAssertNil(google.message)
        XCTAssertEqual(try vault.read()?.refreshToken, refreshToken)
        // The exchange sent the PKCE verifier, no secret, and the code once.
        let exchange = try XCTUnwrap(transport.sent.first)
        XCTAssertEqual(exchange.form["code"], authCode)
        XCTAssertNotNil(exchange.form["code_verifier"])
        XCTAssertNil(exchange.form["client_secret"])
        // The Calendar API got the access token in the header, not the address.
        let calendar = try XCTUnwrap(transport.sent.last)
        XCTAssertEqual(calendar.headers["Authorization"], "Bearer \(accessToken)")
        XCTAssertFalse(calendar.url.contains(accessToken))
    }

    func testTheLogNeverHoldsTokensOrCodes() async {
        let transport = StubTransport()
        googleWorks(transport)
        let google = account(vault: MemoryVault(), transport: transport, keys: softwareKeys)
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        await google.signIn(window: googleSaysYes)
        let text = google.log.map(\.text).joined(separator: "\n")
        XCTAssertFalse(text.isEmpty)
        for secret in [accessToken, refreshToken, authCode, "123456-abcdef"] {
            XCTAssertFalse(text.contains(secret), secret)
        }
    }

    func testUntickedCalendarAccessIsNotASignIn() async throws {
        let vault = MemoryVault()
        let transport = StubTransport()
        transport.answer { $0.url.hasSuffix("/token") ? (200, tokenBody(scope: "openid"), [:]) : nil }
        let google = account(vault: vault, transport: transport)
        await google.signIn(window: googleSaysYes)
        XCTAssertEqual(google.status, .signedOut)
        XCTAssertEqual(google.message, "Holds needs access to your calendar events. Sign in again and leave that box ticked.")
        XCTAssertNil(try vault.read())
    }

    func testAnAnswerForAnotherSignInSendsNothing() async throws {
        let transport = StubTransport()
        googleWorks(transport)
        let google = account(vault: MemoryVault(), transport: transport)
        await google.signIn { _, scheme in URL(string: "\(scheme):/oauthredirect?state=forged&code=\(authCode)")! }
        XCTAssertEqual(google.status, .signedOut)
        XCTAssertTrue(transport.sent.isEmpty, "a forged answer must not reach Google")
    }

    func testClosingTheWindowSaysNothing() async {
        let google = account(vault: MemoryVault(), transport: StubTransport())
        await google.signIn { _, _ in throw GoogleError.cancelled }
        XCTAssertEqual(google.status, .signedOut)
        XCTAssertNil(google.message)
    }

    func testSignOutForgetsThisDeviceOnlyAndAsksGoogleNothing() async throws {
        let vault = MemoryVault(StoredGoogle(account: "anton@example.com", refreshToken: refreshToken))
        let transport = StubTransport()
        let google = account(vault: vault, transport: transport)
        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        google.signOut()
        XCTAssertEqual(google.status, .signedOut)
        XCTAssertNil(try vault.read())
        XCTAssertTrue(transport.sent.isEmpty, "no revoke: that would sign out every device")
    }

    func testDeadTokenShowsTheCardAndKeepsTheName() async throws {
        let vault = MemoryVault(StoredGoogle(account: "anton@example.com", refreshToken: refreshToken))
        let transport = StubTransport()
        transport.answer { _ in (400, #"{"error": "invalid_grant"}"#, [:]) }
        let google = account(vault: vault, transport: transport)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .expired(account: "anton@example.com"))
        XCTAssertTrue(google.showsSignedOutCard)
        XCTAssertNil(try vault.read()?.refreshToken)
        google.dismissCard()
        XCTAssertFalse(google.showsSignedOutCard)
    }

    func testNoConnectionChangesNothing() async throws {
        let stored = StoredGoogle(account: "anton@example.com", refreshToken: refreshToken)
        let vault = MemoryVault(stored)
        let google = account(vault: vault, transport: StubTransport())  // no answers: network error
        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        XCTAssertEqual(try vault.read(), stored)
    }

    func testARecentCheckIsNotRepeated() async {
        let vault = MemoryVault(StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                             lastCheck: clock.addingTimeInterval(-60)))
        let transport = StubTransport()
        let google = account(vault: vault, transport: transport)
        await google.checkIfDue()
        XCTAssertTrue(transport.sent.isEmpty)
    }

    /// The DPoP probe: a refresh without the proof is refused, with it works.
    func testBoundTokenKeepsTheKeyAndUsesItOnEveryRefresh() async throws {
        let vault = MemoryVault()
        let transport = StubTransport()
        transport.answer { $0.form["grant_type"] == "refresh_token" && !$0.hasProof ? (400, #"{"error": "invalid_grant"}"#, [:]) : nil }
        transport.answer { $0.form["grant_type"] == "refresh_token" && $0.hasProof ? (200, tokenBody(refresh: false), [:]) : nil }
        googleWorks(transport)
        let google = account(vault: vault, transport: transport, keys: softwareKeys)
        await google.signIn(window: googleSaysYes)

        XCTAssertEqual(google.status, .signedIn(account: "anton@example.com"))
        let stored = try XCTUnwrap(try vault.read())
        XCTAssertEqual(stored.dpopBound, true)
        XCTAssertNotNil(stored.deviceKey)
        XCTAssertTrue(transport.sent[0].hasProof, "the code exchange carries the proof")
        XCTAssertTrue(google.log.contains { $0.text.contains("the token is bound") })
    }

    func testUnboundTokenDropsTheKey() async throws {
        let vault = MemoryVault()
        let transport = StubTransport()
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        googleWorks(transport)
        let google = account(vault: vault, transport: transport, keys: softwareKeys)
        await google.signIn(window: googleSaysYes)
        let stored = try XCTUnwrap(try vault.read())
        XCTAssertEqual(stored.dpopBound, false)
        XCTAssertNil(stored.deviceKey)
    }

    func testGoogleNonceIsSentAgainOnce() async throws {
        let transport = StubTransport()
        var asked = false
        transport.answer { sent in
            guard sent.form["grant_type"] == "authorization_code" else { return nil }
            if !asked {
                asked = true
                return (400, #"{"error": "use_dpop_nonce"}"#, ["DPoP-Nonce": "n-1"])
            }
            return (200, tokenBody(), [:])
        }
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        transport.answer { $0.url.contains("/calendars/primary/events") ? (200, #"{"summary": "a@example.com"}"#, [:]) : nil }
        let google = account(vault: MemoryVault(), transport: transport, keys: softwareKeys)
        await google.signIn(window: googleSaysYes)
        XCTAssertEqual(google.status, .signedIn(account: "a@example.com"))
        let second = try XCTUnwrap(transport.sent.dropFirst().first)
        let proof = try XCTUnwrap(second.headers["DPoP"])
        let payload = try JSONSerialization.jsonObject(with: Base64URL.decode(String(proof.split(separator: ".")[1]))!) as? [String: Any]
        XCTAssertEqual(payload?["nonce"] as? String, "n-1")
    }

    /// Fable review 2026-12-01, 1: one refusal turns the key off only until
    /// Holds quits. A new start signs in with the key again.
    func testAKeyRefusalDoesNotStickAfterRestart() async throws {
        let transport = StubTransport()
        var refused = false
        transport.answer { sent in
            guard sent.form["grant_type"] == "authorization_code", sent.hasProof, !refused else { return nil }
            refused = true
            return (400, #"{"error": "invalid_dpop_proof"}"#, [:])
        }
        transport.answer { $0.form["grant_type"] == "refresh_token" ? (200, tokenBody(refresh: false), [:]) : nil }
        googleWorks(transport)
        let first = account(vault: MemoryVault(), transport: transport, keys: softwareKeys)
        await first.signIn(window: googleSaysYes)
        XCTAssertEqual(first.status, .signedOut)
        XCTAssertNotNil(first.message)

        let restarted = account(vault: MemoryVault(), transport: transport, keys: softwareKeys)
        await restarted.signIn(window: googleSaysYes)
        XCTAssertEqual(restarted.status, .signedIn(account: "anton@example.com"))
        let exchanges = transport.sent.filter { $0.form["grant_type"] == "authorization_code" }
        XCTAssertEqual(exchanges.count, 2)
        XCTAssertTrue(exchanges[1].hasProof, "after a restart the key is used again")
    }

    /// Review, 2: a kept key with an unknown binding is used, and the check
    /// writes down what it found.
    func testUnknownBindingUsesTheKeptKeyAndLearnsItIsBound() async throws {
        let key = SoftwareDPoPKey()
        let vault = MemoryVault(StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                             deviceKey: key.privateKey.rawRepresentation, dpopBound: nil))
        let transport = StubTransport()
        transport.answer { $0.hasProof ? (200, tokenBody(refresh: false), [:]) : (400, #"{"error": "invalid_request"}"#, [:]) }
        let google = account(vault: vault, transport: transport, keys: softwareKeys)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "a@example.com"))
        // One token refresh; the check then reads the address with a plain Bearer call.
        let refreshes = transport.sent.filter { $0.url.hasSuffix("/token") }
        XCTAssertEqual(refreshes.count, 1)
        XCTAssertTrue(refreshes[0].hasProof)
        XCTAssertEqual(try vault.read()?.dpopBound, true)
    }

    func testUnknownBindingThatOnlyWorksWithoutTheKeyDropsIt() async throws {
        let key = SoftwareDPoPKey()
        let vault = MemoryVault(StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                             deviceKey: key.privateKey.rawRepresentation, dpopBound: nil))
        let transport = StubTransport()
        transport.answer { $0.hasProof ? (400, #"{"error": "invalid_request"}"#, [:]) : (200, tokenBody(refresh: false), [:]) }
        let google = account(vault: vault, transport: transport, keys: softwareKeys)
        await google.checkIfDue()
        XCTAssertEqual(google.status, .signedIn(account: "a@example.com"))
        let stored = try XCTUnwrap(try vault.read())
        XCTAssertEqual(stored.dpopBound, false)
        XCTAssertNil(stored.deviceKey)
    }

    func testBoundTokenCheckSignsWithTheKey() async throws {
        let key = SoftwareDPoPKey()
        let vault = MemoryVault(StoredGoogle(account: "a@example.com", refreshToken: refreshToken,
                                             deviceKey: key.privateKey.rawRepresentation, dpopBound: true))
        let transport = StubTransport()
        transport.answer { $0.hasProof ? (200, tokenBody(refresh: false), [:]) : nil }
        let google = account(vault: vault, transport: transport, keys: softwareKeys)
        await google.checkIfDue()
        // One token refresh; the check then reads the address with a plain Bearer call.
        let refreshes = transport.sent.filter { $0.url.hasSuffix("/token") }
        XCTAssertEqual(refreshes.count, 1)
        XCTAssertTrue(refreshes[0].hasProof)
        XCTAssertNotNil(try vault.read()?.lastCheck)
    }

    func testANonGoogleAddressIsNeverSent() async throws {
        XCTAssertThrowsError(try GoogleURL.make("https://evil.example.com/token")) {
            XCTAssertEqual($0 as? GoogleError, .badAddress)
        }
    }
}
