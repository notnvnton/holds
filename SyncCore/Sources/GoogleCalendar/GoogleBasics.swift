import Foundation
import Security

// Build 10A.1 (stage 10, Fable 2026-12-01): Holds signs in to Google from the
// device itself, with its own short OAuth code and no library. Nothing in this
// module is written to the log except through LogSafe, and no token, code or
// client ID ever leaves it in a log line.

/// Errors of the Google sign-in. Only short, fixed words: safe for the log.
public enum GoogleError: Error, Equatable, Sendable {
    /// No GoogleClient.plist in the app: a build from GitHub without a client.
    case notConfigured
    case random
    case badVerifier
    /// The sign-in came back to an address that is not Holds'.
    case wrongRedirect
    /// The answer belongs to another sign-in, or was changed on the way.
    case stateMismatch
    /// The person said no on Google's page.
    case denied
    case missingCode
    /// The person closed the sign-in window.
    case cancelled
    /// Google answered with an error code, for example "invalid_request".
    case googleRefused(code: String)
    /// The sign-in no longer works: Google answered "invalid_grant" to a refresh.
    case signedOut
    /// The person unticked access to calendar events on Google's page.
    case scopeNotGranted
    /// A request to an address that is not Google's. Never sent.
    case blockedHost
    case network
    case badResponse(status: Int)
    case keychain(status: Int32)
    case deviceKey
    case badAddress
    /// The system's sign-in window did not open.
    case windowFailed
    /// Build 10A.3a: the work calendar has more events in the window than
    /// Holds reads at once (four pages). Treated as "no pass".
    case tooManyEvents

    /// One short line for the log.
    public var logText: String {
        switch self {
        case .notConfigured: return "no client file"
        case .random: return "no random bytes"
        case .badVerifier: return "bad PKCE verifier"
        case .wrongRedirect: return "wrong return address"
        case .stateMismatch: return "state does not match"
        case .denied: return "declined on Google's page"
        case .missingCode: return "no code in the answer"
        case .cancelled: return "window closed"
        case .googleRefused(let code): return "Google said \(code)"
        case .signedOut: return "Google ended the sign-in"
        case .scopeNotGranted: return "calendar access not granted"
        case .blockedHost: return "blocked a request to another host"
        case .network: return "no connection"
        case .badResponse(let status): return "HTTP \(status)"
        case .keychain(let status): return "Keychain \(status)"
        case .deviceKey: return "device key unavailable"
        case .badAddress: return "bad address"
        case .windowFailed: return "sign-in window did not open"
        case .tooManyEvents: return "too many events in the window"
        }
    }

    /// Google's error codes are short words like "invalid_grant". Anything
    /// else is cut down to letters and underscores, so a log line never
    /// carries more than the code.
    static func safeCode(_ text: String) -> String {
        let kept = text.lowercased().filter { ("a"..."z").contains($0) || $0 == "_" }
        return kept.isEmpty ? "unknown" : String(kept.prefix(40))
    }
}

/// Base64 for URLs, without padding (RFC 4648, section 5).
enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rest = base.count % 4
        if rest == 1 { return nil }
        if rest > 0 { base += String(repeating: "=", count: 4 - rest) }
        return Data(base64Encoded: base)
    }
}

enum RandomBytes {
    /// Bytes from the system's secure random source.
    static func make(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else { throw GoogleError.random }
        return Data(bytes)
    }
}

/// Form and query encoding: everything but letters, digits and "-._~" is
/// percent-encoded, so "+" in an address or a token is never read as a space.
enum FormEncoding {
    private static let unreserved: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return set
    }()

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    static func join(_ fields: [(String, String)]) -> String {
        fields.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&")
    }
}

/// Google addresses built from fixed text, checked against GoogleHosts.
/// No force unwraps: a bad address is an error, not a crash.
enum GoogleURL {
    static func make(_ text: String, query: [(String, String)] = []) throws -> URL {
        guard var parts = URLComponents(string: text) else { throw GoogleError.badAddress }
        if !query.isEmpty { parts.percentEncodedQuery = FormEncoding.join(query) }
        guard let url = parts.url, GoogleHosts.isAllowed(url) else { throw GoogleError.badAddress }
        return url
    }
}

/// The only addresses Holds talks to for Google. A request to anything else
/// is refused before it is sent.
public enum GoogleHosts {
    static let allowed: Set<String> = ["accounts.google.com", "oauth2.googleapis.com", "www.googleapis.com"]

    public static func isAllowed(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowed.contains(host),
              url.user == nil, url.password == nil
        else { return false }
        return url.port == nil || url.port == 443
    }
}
