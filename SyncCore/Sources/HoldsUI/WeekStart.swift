import Foundation

/// The first day of the week in Month, Week and the small month (build M).
/// System follows Language & Region; Monday and Sunday override it.
public enum WeekStart: String, CaseIterable, Identifiable, Sendable {
    case system
    case monday
    case sunday

    public var id: String { rawValue }

    /// The name in Settings.
    public var title: String {
        switch self {
        case .system: return "System"
        case .monday: return "Monday"
        case .sunday: return "Sunday"
        }
    }

    /// The calendar with this first weekday. Everything else, the time zone
    /// and the rule for week 1 included, stays as in `base`.
    public func calendar(from base: Calendar = .current) -> Calendar {
        var calendar = base
        switch self {
        case .system: break
        case .monday: calendar.firstWeekday = 2
        case .sunday: calendar.firstWeekday = 1
        }
        return calendar
    }
}

/// Where the week choices are kept: UserDefaults on each device, under the
/// same two keys on the Mac and on iPhone, so stage 6 can carry them over
/// iCloud as they are.
public enum WeekPrefs {
    public static let startKey = "weekStart"
    public static let numbersKey = "showWeekNumbers"

    public static func start(in defaults: UserDefaults = .standard) -> WeekStart {
        WeekStart(rawValue: defaults.string(forKey: startKey) ?? "") ?? .system
    }

    /// Off until the person turns it on.
    public static func showsNumbers(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: numbersKey)
    }
}

/// The days of a month grid, shared by the Mac Month, the Mac small month
/// and the iPhone Month.
public enum MonthDays {
    /// 42 days, six weeks, from the start of the week that holds the 1st.
    public static func grid(of month: Date, calendar: Calendar) -> [Date] {
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let weekday = calendar.component(.weekday, from: start)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
        return (0..<42).map { calendar.date(byAdding: .day, value: $0, to: first) ?? first }
    }

    /// Weekday names, starting on the calendar's first weekday.
    public static func symbols(_ names: [String], calendar: Calendar) -> [String] {
        guard names.count == 7 else { return names }
        let first = calendar.firstWeekday - 1
        return Array(names[first...] + names[..<first])
    }

    /// The number of the week a day falls in, by the calendar's own rule.
    public static func weekNumber(of day: Date, calendar: Calendar) -> Int {
        calendar.component(.weekOfYear, from: day)
    }
}
