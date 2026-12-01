import CryptoKit
import Foundation
import XCTest
@testable import GoogleCalendar

// Build 10A.1. A made-up client: never the real one, which stays out of git.
let testConfig = GoogleClientConfig(clientID: "123456-abcdef.apps.googleusercontent.com",
                                    reversedClientID: "com.googleusercontent.apps.123456-abcdef")!

final class GoogleConfigTests: XCTestCase {
    func testAcceptsAClientAndItsReverse() {
        XCTAssertEqual(testConfig.redirectURI, "com.googleusercontent.apps.123456-abcdef:/oauthredirect")
    }

    func testRefusesAMismatchedReverse() {
        XCTAssertNil(GoogleClientConfig(clientID: "123456-abcdef.apps.googleusercontent.com",
                                        reversedClientID: "com.googleusercontent.apps.999-other"))
        XCTAssertNil(GoogleClientConfig(clientID: "evil.example.com", reversedClientID: "com.example.evil"))
        XCTAssertNil(GoogleClientConfig(clientID: "a b.apps.googleusercontent.com",
                                        reversedClientID: "com.googleusercontent.apps.a b"))
    }

    func testReadsOnlyTheTwoFieldsOfGooglesFile() throws {
        let plist: [String: Any] = [
            "CLIENT_ID": "123456-abcdef.apps.googleusercontent.com",
            "REVERSED_CLIENT_ID": "com.googleusercontent.apps.123456-abcdef",
            "PLIST_VERSION": "1",
            "BUNDLE_ID": "de.ahodge.Holds",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(GoogleClientConfig(plistData: data), testConfig)
        XCTAssertNil(GoogleClientConfig(plistData: Data("nonsense".utf8)))
    }

    func testPrintoutHidesTheClient() {
        XCTAssertFalse("\(testConfig)".contains("123456"))
        XCTAssertFalse(String(reflecting: testConfig).contains("123456"))
    }

    func testNoClientFileMeansNoSignIn() {
        XCTAssertNil(GoogleClientConfig.bundled(in: Bundle(for: Self.self)))
    }
}

final class PKCETests: XCTestCase {
    /// The example in RFC 7636, appendix B.
    func testMatchesTheRFCExample() throws {
        let pkce = try PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testRandomVerifiersAreLongEnoughAndDiffer() throws {
        let a = try PKCE.random()
        let b = try PKCE.random()
        XCTAssertEqual(a.verifier.count, 43)
        XCTAssertNotEqual(a.verifier, b.verifier)
    }

    func testRefusesShortOrOddVerifiers() {
        XCTAssertThrowsError(try PKCE(verifier: "short"))
        XCTAssertThrowsError(try PKCE(verifier: String(repeating: "a", count: 42) + " "))
    }
}

final class AuthRequestTests: XCTestCase {
    private func request(hint: String? = nil) throws -> AuthRequest {
        AuthRequest(config: testConfig, pkce: try PKCE(verifier: String(repeating: "v", count: 43)),
                    state: "state123", loginHint: hint)
    }

    private func items(_ url: URL) -> [String: String] {
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        return Dictionary(uniqueKeysWithValues: (parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testAsksForCalendarEventsOnlyWithPKCE() throws {
        let url = try request().makeURL()
        XCTAssertEqual(url.host, "accounts.google.com")
        let query = items(url)
        XCTAssertEqual(query["scope"], "https://www.googleapis.com/auth/calendar.events")
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["state"], "state123")
        XCTAssertEqual(query["redirect_uri"], testConfig.redirectURI)
        XCTAssertNil(query["client_secret"])
    }

    /// A "+" in an address must reach Google as "+", not as a space.
    func testPlusInTheHintStaysAPlus() throws {
        let url = try request(hint: "anton+work@example.com").makeURL()
        XCTAssertTrue(url.absoluteString.contains("anton%2Bwork%40example.com"))
        XCTAssertEqual(items(url)["login_hint"], "anton+work@example.com")
    }

    func testTakesTheCodeFromHoldsOwnAddress() throws {
        let url = URL(string: "com.googleusercontent.apps.123456-abcdef:/oauthredirect?state=state123&code=4/abc&scope=x")!
        XCTAssertEqual(try request().code(from: url), "4/abc")
    }

    func testRefusesAnotherState() throws {
        let url = URL(string: "com.googleusercontent.apps.123456-abcdef:/oauthredirect?state=other&code=4/abc")!
        XCTAssertThrowsError(try request().code(from: url)) { XCTAssertEqual($0 as? GoogleError, .stateMismatch) }
    }

    func testRefusesAnotherSchemeOrPath() throws {
        for text in ["com.example.evil:/oauthredirect?state=state123&code=4/abc",
                     "com.googleusercontent.apps.123456-abcdef:/other?state=state123&code=4/abc",
                     "com.googleusercontent.apps.123456-abcdef://host/oauthredirect?state=state123&code=4/abc"] {
            XCTAssertThrowsError(try request().code(from: URL(string: text)!), text) {
                XCTAssertEqual($0 as? GoogleError, .wrongRedirect)
            }
        }
    }

    func testRefusesATwiceGivenCode() throws {
        let url = URL(string: "com.googleusercontent.apps.123456-abcdef:/oauthredirect?state=state123&code=4/a&code=4/b")!
        XCTAssertThrowsError(try request().code(from: url)) { XCTAssertEqual($0 as? GoogleError, .wrongRedirect) }
    }

    func testNoOnGooglesPageIsDenied() throws {
        let url = URL(string: "com.googleusercontent.apps.123456-abcdef:/oauthredirect?state=state123&error=access_denied")!
        XCTAssertThrowsError(try request().code(from: url)) { XCTAssertEqual($0 as? GoogleError, .denied) }
    }

    func testTokenRequestsCarryNoSecretInTheAddress() throws {
        let exchange = try TokenRequest.exchange(config: testConfig, code: "4/secret code", verifier: "v")
        XCTAssertEqual(exchange.url?.absoluteString, "https://oauth2.googleapis.com/token")
        XCTAssertEqual(exchange.httpMethod, "POST")
        let body = String(data: exchange.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("code=4%2Fsecret%20code"))
        XCTAssertTrue(body.contains("grant_type=authorization_code"))
        XCTAssertFalse(body.contains("client_secret"))
    }
}

final class GoogleHostsTests: XCTestCase {
    func testOnlyGoogleOverHTTPS() {
        XCTAssertTrue(GoogleHosts.isAllowed(URL(string: "https://oauth2.googleapis.com/token")))
        XCTAssertTrue(GoogleHosts.isAllowed(URL(string: "https://www.googleapis.com/calendar/v3/x")))
        XCTAssertFalse(GoogleHosts.isAllowed(URL(string: "http://oauth2.googleapis.com/token")))
        XCTAssertFalse(GoogleHosts.isAllowed(URL(string: "https://oauth2.googleapis.com.evil.com/token")))
        XCTAssertFalse(GoogleHosts.isAllowed(URL(string: "https://user@oauth2.googleapis.com/token")))
        XCTAssertFalse(GoogleHosts.isAllowed(URL(string: "https://oauth2.googleapis.com:8443/token")))
        XCTAssertFalse(GoogleHosts.isAllowed(URL(string: "https://ahodge.de/token")))
    }
}

final class DPoPTests: XCTestCase {
    func testProofIsAValidES256SignatureOverHeaderAndPayload() throws {
        let key = SoftwareDPoPKey()
        let proof = try DPoPProof.make(key: key, method: "POST", url: URL(string: "https://oauth2.googleapis.com/token?x=1")!,
                                       jti: "id1", nonce: "n1", now: Date(timeIntervalSince1970: 1_800_000_000))
        let parts = proof.split(separator: ".").map(String.init)
        XCTAssertEqual(parts.count, 3)
        let header = try JSONSerialization.jsonObject(with: Base64URL.decode(parts[0])!) as? [String: Any]
        let payload = try JSONSerialization.jsonObject(with: Base64URL.decode(parts[1])!) as? [String: Any]
        XCTAssertEqual(header?["typ"] as? String, "dpop+jwt")
        XCTAssertEqual(header?["alg"] as? String, "ES256")
        XCTAssertEqual(payload?["htm"] as? String, "POST")
        XCTAssertEqual(payload?["htu"] as? String, "https://oauth2.googleapis.com/token")
        XCTAssertEqual(payload?["nonce"] as? String, "n1")
        XCTAssertEqual(payload?["iat"] as? Int, 1_800_000_000)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: Base64URL.decode(parts[2])!)
        XCTAssertTrue(key.privateKey.publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8)))
    }

    func testTheKeyInTheHeaderIsThePublicKey() throws {
        let key = SoftwareDPoPKey()
        let proof = try DPoPProof.make(key: key, method: "POST", url: URL(string: "https://oauth2.googleapis.com/token")!,
                                       jti: "id", nonce: nil, now: Date())
        let header = try JSONSerialization.jsonObject(with: Base64URL.decode(String(proof.split(separator: ".")[0]))!) as? [String: Any]
        let jwk = header?["jwk"] as? [String: String]
        let point = Data([0x04]) + Base64URL.decode(jwk?["x"] ?? "")! + Base64URL.decode(jwk?["y"] ?? "")!
        XCTAssertEqual(point, key.publicKeyX963)
        XCTAssertNil(jwk?["d"], "the private part never goes into a proof")
    }

    func testCodeIdIsTheHashOfTheCode() {
        XCTAssertEqual(DPoPProof.jti(forCode: "abc"), "ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0")
    }
}

final class LogSafeTests: XCTestCase {
    func testEveryRuleCompiles() {
        XCTAssertEqual(LogSafe.rules.count, LogSafe.patternCount)
    }

    func testTokensCodesAndHeadersNeverReachTheLog() {
        let secrets = [
            "ya29.a0AfB_byC-1234567890abcdef",
            "1//0gHdk-abcdefghijklmnop",
            "4/0AeanS0abcdefghijklmnopqrstuv",
            "eyJhbGciOiJFUzI1NiJ9.eyJqdGkiOiIxIn0.c2lnbmF0dXJl",
            "123456-abcdef.apps.googleusercontent.com",
            "com.googleusercontent.apps.123456-abcdef",
        ]
        let line = """
        Authorization: Bearer ya29.a0AfB_byC-1234567890abcdef DPoP: eyJhbGciOiJFUzI1NiJ9.eyJqdGkiOiIxIn0.c2lnbmF0dXJl \
        body refresh_token=1//0gHdk-abcdefghijklmnop&code=4/0AeanS0abcdefghijklmnopqrstuv&state=xyz \
        {"access_token": "ya29.a0AfB_byC-1234567890abcdef"} client 123456-abcdef.apps.googleusercontent.com \
        back to com.googleusercontent.apps.123456-abcdef:/oauthredirect
        """
        let clean = LogSafe.scrub(line)
        for secret in secrets { XCTAssertFalse(clean.contains(secret), secret) }
        XCTAssertFalse(clean.contains("xyz"))
    }

    func testOrdinaryLinesStayAsTheyAre() {
        let line = "Pass (timer): 2 blocks created, 0 deleted · Google: sign-in checked"
        XCTAssertEqual(LogSafe.scrub(line), line)
        let probe = "Google: DPoP check: a refresh with the key works, the token is bound"
        XCTAssertEqual(LogSafe.scrub(probe), probe)
    }

    func testAHeaderTokenWithoutAKnownPrefixIsStillHidden() {
        let clean = LogSafe.scrub("Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123")
        XCTAssertFalse(clean.contains("abcdefghijklmnopqrstuvwxyz0123"))
    }

    func testPrintoutsHideTokens() {
        let stored = StoredGoogle(account: "a@example.com", refreshToken: "1//secret", deviceKey: Data([1, 2]))
        XCTAssertFalse("\(stored)".contains("1//secret"))
        XCTAssertFalse(String(reflecting: stored).contains("1//secret"))
    }
}
