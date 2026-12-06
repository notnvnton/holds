import Foundation

/// A work meeting as Google describes it, for the card of a meeting that has
/// no copy on this device yet. Memory only, never logged or stored.
public struct MeetingInfo: Equatable, Sendable {
    public struct Guest: Equatable, Sendable {
        public let name: String
        /// Google's word: "accepted", "declined", "tentative", "needsAction".
        public let response: String
        public let isSelf: Bool

        public init(name: String, response: String, isSelf: Bool) {
            self.name = name
            self.response = response
            self.isSelf = isSelf
        }
    }

    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    /// The description as plain text.
    public var notes: String?
    /// Where a call link may be: the Meet link, the conference entry points,
    /// and the description as Google sent it, so links inside tags count.
    public var callTexts: [String]
    public var organizerName: String?
    public var organizerIsSelf: Bool
    public var hasGuests: Bool
    /// Empty until the whole meeting is read.
    public var guests: [Guest]
    public var iCalUID: String?
    /// This account's answer, in Google's words.
    public var myResponse: String?

    public init(title: String, start: Date, end: Date, isAllDay: Bool, location: String? = nil,
                notes: String? = nil, callTexts: [String] = [], organizerName: String? = nil,
                organizerIsSelf: Bool, hasGuests: Bool, guests: [Guest] = [], iCalUID: String?,
                myResponse: String?) {
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.callTexts = callTexts
        self.organizerName = organizerName
        self.organizerIsSelf = organizerIsSelf
        self.hasGuests = hasGuests
        self.guests = guests
        self.iCalUID = iCalUID
        self.myResponse = myResponse
    }
}

/// Google keeps a description as HTML when it was written in Google Calendar
/// and as plain text when it came from another calendar. The card shows text.
public enum PlainText {
    public static func fromHTML(_ text: String) -> String {
        guard text.range(of: "</?[a-zA-Z][a-zA-Z0-9]*(\\s[^>]*)?/?>", options: .regularExpression) != nil else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out = text
        let breaks: [(String, String)] = [
            ("<br\\s*/?>", "\n"), ("</p\\s*>", "\n"), ("</div\\s*>", "\n"),
            ("</h[1-6]\\s*>", "\n"), ("</[uo]l\\s*>", "\n"),
            ("<li(\\s[^>]*)?>", "\n• "), ("</li\\s*>", ""),
        ]
        for (pattern, line) in breaks {
            out = out.replacingOccurrences(of: pattern, with: line, options: [.regularExpression, .caseInsensitive])
        }
        out = links(out)
        out = out.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        out = entities(out)
        out = out.replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
        out = out.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A web link keeps its address after its words, so it can still be
    /// opened from the card; a link whose words are the address stays once.
    private static func links(_ text: String) -> String {
        guard let pattern = try? NSRegularExpression(
            pattern: "<a\\s[^>]*href\\s*=\\s*[\"']([^\"']*)[\"'][^>]*>(.*?)</a\\s*>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return text }
        var out = text
        let range = NSRange(out.startIndex..., in: out)
        for match in pattern.matches(in: out, range: range).reversed() {
            guard let whole = Range(match.range, in: out),
                  let hrefRange = Range(match.range(at: 1), in: out),
                  let wordsRange = Range(match.range(at: 2), in: out) else { continue }
            let href = entities(String(out[hrefRange]))
            let words = entities(String(out[wordsRange])
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isWeb = href.lowercased().hasPrefix("http://") || href.lowercased().hasPrefix("https://")
            let shown: String
            if words.isEmpty {
                shown = isWeb ? href : ""
            } else if !isWeb || words == href || href.hasSuffix(words) {
                shown = words
            } else {
                shown = "\(words) (\(href))"
            }
            out.replaceSubrange(whole, with: escaped(shown))
        }
        return out
    }

    /// Text put back into HTML before the tags go and the entities are read.
    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
    ]

    private static func entities(_ text: String) -> String {
        guard text.contains("&"),
              let pattern = try? NSRegularExpression(pattern: "&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);") else {
            return text
        }
        var out = text
        let range = NSRange(out.startIndex..., in: out)
        for match in pattern.matches(in: out, range: range).reversed() {
            guard let whole = Range(match.range, in: out), let nameRange = Range(match.range(at: 1), in: out) else {
                continue
            }
            let name = String(out[nameRange])
            let value: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                value = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else if name.hasPrefix("#") {
                value = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            } else {
                value = named[name.lowercased()]
            }
            if let value { out.replaceSubrange(whole, with: value) }
        }
        return out
    }
}
