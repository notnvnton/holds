import Foundation

/// Where the person works for a stretch of time, from Google's working
/// location: at home, in an office, or somewhere else. Only the Google
/// sign-in has it; the device's calendars don't carry it. It is a label for
/// the day, not a meeting: it holds no time and opens no card.
public struct WorkPlace: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case home, office, other
    }

    public let kind: Kind
    /// The office's or the place's own name; empty when there is none.
    public let name: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool

    public init(kind: Kind, name: String, start: Date, end: Date, isAllDay: Bool) {
        self.kind = kind
        self.name = name
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
    }

    /// The places of one day in the order the row above it shows them: the
    /// one for the whole day first, then those for part of it by start.
    /// Google may hold the same place twice for a day (a repeating one and a
    /// single one); it shows once.
    public static func on(_ day: Date, _ places: [WorkPlace], calendar: Calendar = .current) -> [WorkPlace] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        let sorted = places
            .filter { $0.end > start && $0.start < end }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.start != b.start { return a.start < b.start }
                return a.name < b.name
            }
        var shown: [WorkPlace] = []
        for place in sorted where !shown.contains(place) {
            shown.append(place)
        }
        return shown
    }
}
