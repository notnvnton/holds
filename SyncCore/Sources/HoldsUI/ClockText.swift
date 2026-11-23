import Foundation

/// Times of day as Holds shows them everywhere: two-digit hours, like the
/// hour labels in the grid (05:00, not 5:00). A Mac or iPhone set to a
/// 12-hour clock still gets AM and PM.
public enum ClockText {
    private static let style = Date.FormatStyle.dateTime
        .hour(.twoDigits(amPM: .abbreviated))
        .minute(.twoDigits)

    /// "05:00"
    public static func time(_ date: Date) -> String {
        date.formatted(style)
    }

    /// "05:00 to 09:30"
    public static func range(_ start: Date, _ end: Date) -> String {
        "\(time(start)) to \(time(end))"
    }
}
