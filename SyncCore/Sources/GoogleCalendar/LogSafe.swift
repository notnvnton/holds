import Foundation

/// Rule for every log line that may be copied (stage 10, threat review
/// 2026-11-30): tokens, codes and request headers never reach the log.
/// Holds' Google code writes only fixed words; this is the second fence,
/// run over the whole log before "Copy log" puts it on the clipboard.
public enum LogSafe {
    static let patternCount = 9

    /// Compiled once. A pattern that fails to compile drops out, and the test
    /// that counts them (patternCount) fails, so no try! is needed here.
    static let rules: [(NSRegularExpression, String)] = [
        // JWTs: ID tokens, DPoP proofs.
        (#"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+(\.[A-Za-z0-9_\-]*)?"#, "[hidden]"),
        // Google access tokens and refresh tokens.
        (#"ya29\.[A-Za-z0-9._\-]+"#, "[hidden]"),
        (#"1//[A-Za-z0-9._\-]+"#, "[hidden]"),
        // Google authorization codes.
        (#"4/[0-9A-Za-z_\-]{10,}"#, "[hidden]"),
        // Authorization headers. A token is long: "DPoP check" in Holds' own
        // log lines stays as it is (10A.1, first sign-in on M1, 15:02).
        (#"(?i)\b(bearer|dpop)\s+[A-Za-z0-9._\-~+/=]{16,}"#, "$1 [hidden]"),
        // Form fields and query items that carry secrets.
        (#"(?i)\b(code|code_verifier|refresh_token|access_token|id_token|client_secret|state)=[^&\s"']+"#, "$1=[hidden]"),
        // The same names as JSON keys.
        (#"(?i)"(access_token|refresh_token|id_token|code)"\s*:\s*"[^"]*""#, "\"$1\":\"[hidden]\""),
        // The OAuth client, both ways round.
        (#"[0-9]+-[A-Za-z0-9]+\.apps\.googleusercontent\.com"#, "[client]"),
        (#"com\.googleusercontent\.apps\.[0-9]+-[A-Za-z0-9]+"#, "[client]"),
    ].compactMap { pattern, template in
        (try? NSRegularExpression(pattern: pattern)).map { ($0, template) }
    }

    public static func scrub(_ text: String) -> String {
        var result = text
        for (rule, template) in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }
}
