import CryptoKit
import Foundation

/// PKCE (RFC 7636): a one-time secret on the device and its hash in the
/// sign-in address. Only the device that started the sign-in can finish it.
public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String

    public init(verifier: String) throws {
        guard (43...128).contains(verifier.count), verifier.allSatisfy(Self.isUnreserved) else {
            throw GoogleError.badVerifier
        }
        self.verifier = verifier
        challenge = Self.challenge(for: verifier)
    }

    /// 32 random bytes, 43 characters: the shortest verifier the RFC allows.
    public static func random() throws -> PKCE {
        try PKCE(verifier: Base64URL.encode(try RandomBytes.make(32)))
    }

    /// S256: Base64URL of the SHA-256 of the verifier.
    static func challenge(for verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func isUnreserved(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "-._~".contains(character))
    }
}

/// One sign-in: the address of Google's page, and the check of what comes back.
public struct AuthRequest: Sendable {
    public static let endpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    /// The only access Holds asks for (stage 10, 2026-11-29).
    public static let scope = "https://www.googleapis.com/auth/calendar.events"

    public let config: GoogleClientConfig
    public let pkce: PKCE
    public let state: String
    public let loginHint: String?

    public init(config: GoogleClientConfig, loginHint: String? = nil) throws {
        self.init(config: config, pkce: try PKCE.random(), state: Base64URL.encode(try RandomBytes.make(24)),
                  loginHint: loginHint)
    }

    init(config: GoogleClientConfig, pkce: PKCE, state: String, loginHint: String?) {
        self.config = config
        self.pkce = pkce
        self.state = state
        self.loginHint = loginHint
    }

    /// Google's sign-in page. "consent" every time, because a refresh token
    /// bound to the device key (DPoP) is given only with a fresh consent.
    public func makeURL() throws -> URL {
        var fields = [
            ("client_id", config.clientID),
            ("redirect_uri", config.redirectURI),
            ("response_type", "code"),
            ("scope", Self.scope),
            ("code_challenge", pkce.challenge),
            ("code_challenge_method", "S256"),
            ("state", state),
            ("prompt", "select_account consent"),
        ]
        if let loginHint, !loginHint.isEmpty { fields.append(("login_hint", loginHint)) }
        return try GoogleURL.make(Self.endpoint, query: fields)
    }

    /// The code from the address Google returned to. Anything unexpected is
    /// refused: another scheme or path, a missing or changed state, or a
    /// parameter that appears twice.
    public func code(from callback: URL) throws -> String {
        guard let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == config.redirectScheme.lowercased(),
              parts.host == nil || parts.host == "",
              parts.path == "/oauthredirect",
              parts.fragment == nil
        else { throw GoogleError.wrongRedirect }
        let items = parts.queryItems ?? []
        func single(_ name: String) throws -> String? {
            let found = items.filter { $0.name == name }
            guard found.count <= 1 else { throw GoogleError.wrongRedirect }
            return found.first?.value
        }
        guard let returnedState = try single("state"), returnedState == state else {
            throw GoogleError.stateMismatch
        }
        if let error = try single("error") {
            throw error == "access_denied" ? GoogleError.denied : GoogleError.googleRefused(code: GoogleError.safeCode(error))
        }
        guard let code = try single("code"), !code.isEmpty else { throw GoogleError.missingCode }
        return code
    }
}

/// Requests to Google's token address. Form bodies, never query strings, so
/// codes and tokens are not part of any URL.
public enum TokenRequest {
    public static let endpoint = "https://oauth2.googleapis.com/token"

    public static func exchange(config: GoogleClientConfig, code: String, verifier: String) throws -> URLRequest {
        try post([
            ("client_id", config.clientID),
            ("code", code),
            ("code_verifier", verifier),
            ("grant_type", "authorization_code"),
            ("redirect_uri", config.redirectURI),
        ])
    }

    public static func refresh(config: GoogleClientConfig, refreshToken: String) throws -> URLRequest {
        try post([
            ("client_id", config.clientID),
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
        ])
    }

    private static func post(_ fields: [(String, String)]) throws -> URLRequest {
        var request = URLRequest(url: try GoogleURL.make(endpoint))
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(FormEncoding.join(fields).utf8)
        return request
    }
}

/// What Google gives after a sign-in or a refresh. The access token lives
/// only in memory; the refresh token goes to the Keychain.
public struct TokenGrant: Sendable {
    public let accessToken: String
    public let expiresAt: Date
    public let refreshToken: String?

    private struct Body: Decodable {
        let access_token: String
        let expires_in: Int?
        let refresh_token: String?
        let scope: String?
    }

    /// Refuses an answer without calendar access: Google lets people untick
    /// it on the consent page.
    static func parse(_ data: Data, now: Date, requireScope: Bool) throws -> TokenGrant {
        guard let body = try? JSONDecoder().decode(Body.self, from: data), !body.access_token.isEmpty else {
            throw GoogleError.googleRefused(code: "bad_token_answer")
        }
        if requireScope {
            let scopes = Set((body.scope ?? "").split(separator: " ").map(String.init))
            guard scopes.contains(AuthRequest.scope) else { throw GoogleError.scopeNotGranted }
        }
        // A minute early, so a token never expires on the way.
        let seconds = max(0, (body.expires_in ?? 3600) - 60)
        return TokenGrant(accessToken: body.access_token, expiresAt: now.addingTimeInterval(TimeInterval(seconds)),
                          refreshToken: body.refresh_token)
    }

    /// Google's error answer: {"error": "invalid_grant", ...}. Only the code.
    static func errorCode(in data: Data) -> String? {
        struct Failure: Decodable { let error: String? }
        guard let code = (try? JSONDecoder().decode(Failure.self, from: data))?.error else { return nil }
        return GoogleError.safeCode(code)
    }
}

// Tokens never show in a printout.
extension TokenGrant: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "TokenGrant(hidden, until \(expiresAt))" }
    public var debugDescription: String { description }
}
