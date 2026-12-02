import Foundation

/// Build 1.0.1: where the red "now" line sits in one day column. Asked again
/// every minute, so the line leaves yesterday's column at midnight and appears
/// in today's. Until 1.0.1 the column was picked once, when the grid was drawn,
/// and after midnight the line kept going down past the end of yesterday.
public enum NowPosition {
    /// Hours from the start of `day` to `now`, or nil when `now` is not on
    /// that day: then the column shows no line.
    public static func hours(in day: Date, now: Date, calendar: Calendar = .current) -> Double? {
        guard calendar.isDate(now, inSameDayAs: day) else { return nil }
        return now.timeIntervalSince(calendar.startOfDay(for: day)) / 3600
    }
}
