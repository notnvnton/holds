import EventKit
import Foundation

/// How often a repeating event repeats, in a word or two (mockup
/// S10hRepeatTitle): "daily", "every 2 weeks". Only a rule that repeats the
/// first date and nothing more gets words; anything richer ("Mon to Fri",
/// "2nd Tuesday") stays a plain "repeats", since short and right beats
/// precise and wrong.
public struct RepeatPattern: Equatable, Sendable {
    public enum Unit: Equatable, Sendable {
        case day, week, month, year
    }

    public let unit: Unit
    public let interval: Int

    public init?(unit: Unit, interval: Int) {
        guard interval >= 1, interval <= 999 else { return nil }
        self.unit = unit
        self.interval = interval
    }

    /// "daily", "weekly", "every 2 weeks".
    public var phrase: String {
        if interval == 1 {
            switch unit {
            case .day: return "daily"
            case .week: return "weekly"
            case .month: return "monthly"
            case .year: return "yearly"
            }
        }
        let noun: String
        switch unit {
        case .day: noun = "days"
        case .week: noun = "weeks"
        case .month: noun = "months"
        case .year: noun = "years"
        }
        return "every \(interval) \(noun)"
    }

    /// A calendar rule as plain values, so the choice can be tested without
    /// EventKit. Weekdays count 1 = Sunday to 7 = Saturday, as `EKWeekday`
    /// and `Calendar` do.
    public struct Shape: Equatable, Sendable {
        public var unit: Unit
        public var interval: Int
        public var weekdays: [Int]
        /// A day with a week number: "2nd Tuesday", "last Friday".
        public var hasNumberedWeekday: Bool
        public var monthDays: [Int]
        public var months: [Int]
        /// Weeks or days of the year, or set positions.
        public var hasOtherFilters: Bool

        public init(unit: Unit, interval: Int, weekdays: [Int] = [], hasNumberedWeekday: Bool = false,
                    monthDays: [Int] = [], months: [Int] = [], hasOtherFilters: Bool = false) {
            self.unit = unit
            self.interval = interval
            self.weekdays = weekdays
            self.hasNumberedWeekday = hasNumberedWeekday
            self.monthDays = monthDays
            self.months = months
            self.hasOtherFilters = hasOtherFilters
        }
    }

    /// Words for the rule, or nil when it does more than repeat the first
    /// date. A rule may name the first date's own weekday, day or month
    /// (calendars often write it out): that is still plain.
    public static func plain(_ shape: Shape, start: Date, calendar: Calendar) -> RepeatPattern? {
        guard !shape.hasNumberedWeekday, !shape.hasOtherFilters else { return nil }
        let first = calendar.dateComponents([.weekday, .day, .month], from: start)
        if !shape.weekdays.isEmpty {
            guard shape.unit == .week, let weekday = first.weekday, shape.weekdays == [weekday] else { return nil }
        }
        if !shape.monthDays.isEmpty {
            guard shape.unit == .month || shape.unit == .year, let day = first.day,
                  shape.monthDays == [day] else { return nil }
        }
        if !shape.months.isEmpty {
            guard shape.unit == .year, let month = first.month, shape.months == [month] else { return nil }
        }
        return RepeatPattern(unit: shape.unit, interval: shape.interval)
    }

    /// The event's own rule in words; nil with no rule, several rules, or a
    /// rule richer than "every N units". Read in the event's time zone, where
    /// its weekdays and days are counted.
    public init?(event: EKEvent) {
        guard let rules = event.recurrenceRules, rules.count == 1, let rule = rules.first,
              let start = event.startDate else { return nil }
        let unit: Unit
        switch rule.frequency {
        case .daily: unit = .day
        case .weekly: unit = .week
        case .monthly: unit = .month
        case .yearly: unit = .year
        @unknown default: return nil
        }
        let days = rule.daysOfTheWeek ?? []
        let shape = Shape(
            unit: unit,
            interval: rule.interval,
            weekdays: days.map { $0.dayOfTheWeek.rawValue },
            hasNumberedWeekday: days.contains { $0.weekNumber != 0 },
            monthDays: (rule.daysOfTheMonth ?? []).map(\.intValue),
            months: (rule.monthsOfTheYear ?? []).map(\.intValue),
            hasOtherFilters: !(rule.weeksOfTheYear ?? []).isEmpty
                || !(rule.daysOfTheYear ?? []).isEmpty
                || !(rule.setPositions ?? []).isEmpty
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = event.timeZone ?? .current
        guard let pattern = Self.plain(shape, start: start, calendar: calendar) else { return nil }
        self = pattern
    }
}

/// The words above a choice for a repeating meeting or plan (mockup
/// S10hRepeatTitle), the same on Mac and iPhone.
public enum RepeatText {
    /// "Standup repeats daily", or "Standup repeats" without plain words.
    public static func title(_ name: String, _ pattern: RepeatPattern?) -> String {
        guard let pattern else { return "\(name) repeats" }
        return "\(name) repeats \(pattern.phrase)"
    }

    /// "This one is Wed, 2 Dec."
    public static func thisOne(_ date: Date) -> String {
        "This one is \(DayText.short(date))."
    }

    /// The line under the title when a repeating plan of one's own changes.
    /// An edit names no time; a delete has no new start.
    public static func change(on date: Date, newStart: Date?, isEdit: Bool) -> String {
        let day = DayText.short(date)
        if isEdit {
            return "Change only on \(day), or this one and every later one?"
        }
        guard let newStart else {
            return "Delete only on \(day), or this one and every later one?"
        }
        return "Move to \(ClockText.time(newStart)) only on \(day), or on this day and every later one?"
    }
}
