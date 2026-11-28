import CoreGraphics
import Foundation

/// Build 6D.1, Anton 2026-11-28 13:40: reminders due at the same time stand
/// side by side, like meetings at the same time in Calendar, not one under
/// the other (that read as 15:00 and 15:30). Rows that would overlap form a
/// group and share the day's width. A column is never narrower than the
/// platform allows: with more reminders than columns, the last column says
/// "+N". The same on Mac and iPhone.
public enum ReminderStack {
    /// A reminder's place: its column in its group, and the group's width.
    public struct Place: Equatable, Sendable {
        /// The reminder's position in the list passed in.
        public let index: Int
        public let column: Int
        public let columns: Int
        public let top: CGFloat
    }

    /// The last column of a group that did not fit: how many it stands for.
    public struct More: Equatable, Sendable {
        public let column: Int
        public let columns: Int
        public let top: CGFloat
        public let count: Int
    }

    /// `ys`: the tops the rows want, in time order. Rows overlap when one
    /// starts before the group's lowest bottom.
    public static func layout(_ ys: [CGFloat], rowHeight: CGFloat, maxColumns: Int) -> (places: [Place], more: [More]) {
        let limit = max(maxColumns, 1)
        var places: [Place] = []
        var more: [More] = []
        var start = 0
        while start < ys.count {
            var end = start + 1
            var bottom = ys[start] + rowHeight
            while end < ys.count, ys[end] < bottom {
                bottom = max(bottom, ys[end] + rowHeight)
                end += 1
            }
            let count = end - start
            if count <= limit {
                for i in start..<end {
                    places.append(Place(index: i, column: i - start, columns: count, top: ys[i]))
                }
            } else {
                let shown = limit - 1
                for i in start..<(start + shown) {
                    places.append(Place(index: i, column: i - start, columns: limit, top: ys[i]))
                }
                more.append(More(column: shown, columns: limit, top: ys[start], count: count - shown))
            }
            start = end
        }
        return (places, more)
    }

    /// "+8", or "10 reminders" when the group has only one column.
    public static func moreText(_ more: More) -> String {
        more.column == 0 ? "\(more.count) reminders" : "+\(more.count)"
    }

    /// Build 6D.2: every reminder of the group that starts at `top`, as
    /// positions in `ys`, for the list that unfolds from "+N". The groups
    /// are found as in `layout`.
    public static func group(at top: CGFloat, in ys: [CGFloat], rowHeight: CGFloat) -> Range<Int>? {
        var start = 0
        while start < ys.count {
            var end = start + 1
            var bottom = ys[start] + rowHeight
            while end < ys.count, ys[end] < bottom {
                bottom = max(bottom, ys[end] + rowHeight)
                end += 1
            }
            if ys[start] == top { return start..<end }
            start = end
        }
        return nil
    }
}

/// Words for a reminder, the same on Mac and iPhone (build 6D.2).
public enum ReminderText {
    /// "Today, 11:00", "Tomorrow, 09:00", or "Fri, 28 Nov, 09:00".
    public static func due(_ due: Date) -> String {
        let calendar = Calendar.current
        let time = ClockText.time(due)
        if calendar.isDateInToday(due) { return "Today, \(time)" }
        if calendar.isDateInTomorrow(due) { return "Tomorrow, \(time)" }
        let day = "\(due.formatted(.dateTime.weekday(.abbreviated))), \(due.formatted(.dateTime.day())) \(due.formatted(.dateTime.month(.abbreviated)))"
        return "\(day), \(time)"
    }

    /// "15:00 · 4 reminders": the head of the unfolded list.
    public static func groupHead(_ due: Date, count: Int) -> String {
        "\(ClockText.time(due)) · \(count) reminder\(count == 1 ? "" : "s")"
    }
}
