import Foundation

/// What Siri hands "Add plan" as the plan's name is whatever the person said,
/// time included: "Plan a meeting for today at 7 PM" (found 2026-11-27).
/// A date with a time inside the name becomes the start and leaves the name,
/// with the little word that led into it: "Lunch with Max tomorrow at 1 PM"
/// is "Lunch with Max", tomorrow at 13:00.
public enum PlanPhrase {

    public struct Parts: Equatable, Sendable {
        /// The name without the date. Empty if the person said only a time.
        public let title: String
        /// The start found in the name, if it held a time.
        public let start: Date?
    }

    /// Words that only lead into a time: "for today at 7 PM", "on Monday at 9".
    static let leadIns: Set<String> = ["for", "at", "on", "from", "by", "around", "about", "starting", "this", "next"]

    /// Words that say nothing as a name of their own: "the 25th at 5 PM" and
    /// "later today at 7 PM" hold a time and no name.
    static let fillers: Set<String> = leadIns.union(["the", "in", "coming", "early", "late", "later"])

    /// A date alone ("Dinner on Monday") has no time, so it is no start: the
    /// name stays as said and Siri asks when it starts.
    static func hasTime(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.rangeOfCharacter(from: .decimalDigits) != nil
            || lower.contains("noon") || lower.contains("midnight")
    }

    /// `startingOn`: the start Siri already took from the sentence, if any.
    /// Then a day without a time that names that same day leaves the name
    /// too: Siri gave "Coffee for tomorrow" with the start tomorrow at 9
    /// (found 2026-11-27, build 5F). A day that is not the start's day stays
    /// in the name as said.
    public static func split(_ text: String, startingOn known: Date? = nil,
                             calendar: Calendar = .current) -> Parts {
        let said = clean(text)
        guard !said.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let match = detector.firstMatch(in: said, options: [], range: NSRange(said.startIndex..., in: said)),
              let date = match.date,
              let range = Range(match.range, in: said)
        else { return Parts(title: said, start: nil) }
        let timed = hasTime(String(said[range]))
        let sameDay = known.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        guard timed || sameDay else { return Parts(title: said, start: nil) }

        let nameEnd = endOfName(in: said, range: range, date: date, timed: timed,
                                detector: detector, calendar: calendar)
        let before = dropLeadIns(String(said[..<nameEnd]))
        let after = clean(String(said[range.upperBound...]))
        let title = clean([before, after].filter { !$0.isEmpty }.joined(separator: " "))
        return Parts(title: title, start: timed ? date : nil)
    }

    /// Where the name ends and the date begins. The detector takes a meal right
    /// before a date as part of it: "dinner tomorrow at 9 PM" came back whole,
    /// the name was empty and Siri asked for it again and again. A word is
    /// handed back to the name if the date stays the same without it, so there
    /// is no list of meals to keep up with Apple's.
    private static func endOfName(in said: String, range: Range<String.Index>, date: Date, timed: Bool,
                                  detector: NSDataDetector, calendar: Calendar) -> String.Index {
        var dateStart = range.lowerBound
        var returned: [String] = []
        while let space = said[dateStart..<range.upperBound].firstIndex(where: \.isWhitespace),
              let next = said[space..<range.upperBound].firstIndex(where: { !$0.isWhitespace }) {
            let word = clean(String(said[dateStart..<space]))
            // "noon tomorrow" and "tomorrow" are the same moment to the
            // detector, so a word that is a time never leaves the date.
            guard !hasTime(word), found(in: word, by: detector) == nil,
                  let rest = found(in: String(said[next..<range.upperBound]), by: detector), rest.toTheEnd
            else { break }
            // Without a time "dinner tomorrow" is 18:00 and "tomorrow" is
            // 12:00: only the day can be compared.
            let same = timed
                ? hasTime(rest.text) && abs(rest.date.timeIntervalSince(date)) < 1
                : calendar.isDate(rest.date, inSameDayAs: date)
            guard same else { break }
            returned.append(word.lowercased())
            dateStart = next
        }
        return returned.contains { !fillers.contains($0) } ? dateStart : range.lowerBound
    }

    private static func found(in text: String, by detector: NSDataDetector)
        -> (text: String, date: Date, toTheEnd: Bool)? {
        guard let match = detector.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
              let date = match.date, let range = Range(match.range, in: text)
        else { return nil }
        return (String(text[range]), date, range.upperBound == text.endIndex)
    }

    /// Trims spaces and loose punctuation at both ends.
    static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:-–—")))
    }

    static func dropLeadIns(_ text: String) -> String {
        var words = clean(text).split(separator: " ").map(String.init)
        while let last = words.last, leadIns.contains(clean(last).lowercased()) {
            words.removeLast()
        }
        return clean(words.joined(separator: " "))
    }
}
