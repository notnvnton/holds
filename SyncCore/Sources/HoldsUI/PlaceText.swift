import Foundation
import SyncCore

/// How the row above the day names a working location: the place's own
/// name, else "Office" or "Home"; with a time when the place covers only
/// part of the day. A place of one's own without a name has no word: the
/// pin stands alone rather than a made-up word.
public enum PlaceText {
    public static func word(_ place: WorkPlace) -> String {
        let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch place.kind {
        case .home: return "Home"
        case .office: return name.isEmpty ? "Office" : name
        case .other: return name
        }
    }

    /// What VoiceOver reads when the line shows no word.
    public static func spoken(_ place: WorkPlace, on day: Date) -> String {
        let text = text(place, on: day)
        return text.isEmpty ? "Work place" : (word(place).isEmpty ? "Work place \(text)" : text)
    }

    /// "Office", "Office until 13:00", "Home from 13:00", or
    /// "Office 10:00 to 13:00" for a stretch in the middle of the day.
    public static func text(_ place: WorkPlace, on day: Date, calendar: Calendar = .current,
                            locale: Locale = .current) -> String {
        let word = word(place)
        let dayStart = calendar.startOfDay(for: day)
        guard !place.isAllDay,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return word }
        let zone = calendar.timeZone
        let when: String
        switch (place.start <= dayStart, place.end >= dayEnd) {
        case (true, true): return word
        case (true, false): when = "until \(ClockText.time(place.end, locale: locale, timeZone: zone))"
        case (false, true): when = "from \(ClockText.time(place.start, locale: locale, timeZone: zone))"
        case (false, false): when = ClockText.range(place.start, place.end, locale: locale, timeZone: zone)
        }
        return word.isEmpty ? when : "\(word) \(when)"
    }

    /// The SF Symbol for each kind: a house, an office building, a pin.
    public static func symbol(_ kind: WorkPlace.Kind) -> String {
        switch kind {
        case .home: return "house"
        case .office: return "building.2"
        case .other: return "mappin"
        }
    }
}
