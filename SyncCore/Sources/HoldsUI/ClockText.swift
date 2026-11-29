import Foundation

/// Times of day as Holds shows them everywhere: two-digit hours, like the
/// hour labels in the grid (05:00, not 5:00). A Mac or iPhone set to a
/// 12-hour clock still gets AM and PM; the two-digit hour stays there too
/// ("05:30 PM", Anton 2026-11-29 17:02).
public enum ClockText {
    private static func style(_ locale: Locale, _ timeZone: TimeZone) -> Date.FormatStyle {
        var style = Date.FormatStyle.dateTime
            .hour(.twoDigits(amPM: .abbreviated))
            .minute(.twoDigits)
        style.locale = locale
        style.timeZone = timeZone
        return style
    }

    /// "05:00", or "05:00 PM" on a 12-hour clock.
    public static func time(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(style(locale, timeZone))
    }

    /// "05:00 to 09:30". Build 6M (mockup S10bNowTime): on a 12-hour clock
    /// both ends in the same half of the same day share one AM or PM,
    /// "02:30 to 04:30 PM"; "11:00 AM to 01:00 PM" keeps both.
    public static func range(_ start: Date, _ end: Date,
                             locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let first = time(start, locale: locale, timeZone: timeZone)
        let last = time(end, locale: locale, timeZone: timeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = timeZone
        func half(_ date: Date) -> String {
            calendar.component(.hour, from: date) < 12 ? calendar.amSymbol : calendar.pmSymbol
        }
        let mark = half(start)
        guard !mark.isEmpty, mark == half(end), calendar.isDate(start, inSameDayAs: end),
              first.contains(mark), last.contains(mark) else {
            return "\(first) to \(last)"
        }
        let bare = first.replacingOccurrences(of: mark, with: "").trimmingCharacters(in: .whitespaces)
        return "\(bare) to \(last)"
    }

    /// Whether this Mac or iPhone uses a 12-hour clock.
    public static func uses12Hour(_ locale: Locale = .current) -> Bool {
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
    }

    /// The grid's hour labels (build 6M): "13:00" on a 24-hour clock, "1 PM"
    /// on a 12-hour one, as in Calendar. No minutes there, so no leading zero.
    public static func hour(_ hour: Int, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard uses12Hour(locale) else { return String(format: "%02d:00", hour) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: hour)) else {
            return String(format: "%02d:00", hour)
        }
        var style = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .abbreviated))
        style.locale = locale
        style.timeZone = timeZone
        return date.formatted(style)
    }
}
