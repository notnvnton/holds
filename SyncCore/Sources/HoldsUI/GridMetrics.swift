import CoreGraphics
import Foundation
import SyncCore

/// The geometry of a day grid: where an event sits, how a drag distance
/// turns into minutes, and which time is under the pointer. Pure math with
/// no views, so the same numbers drive the Mac menu bar, the Mac window and,
/// later, iPhone and iPad.
public struct GridMetrics: Equatable, Sendable {
    public var hourHeight: CGFloat
    public var labelWidth: CGFloat
    public var gap: CGFloat

    public init(hourHeight: CGFloat = 36, labelWidth: CGFloat = 38, gap: CGFloat = 4) {
        self.hourHeight = hourHeight
        self.labelWidth = labelWidth
        self.gap = gap
    }

    /// Steps for dragging, resizing and new plans.
    public static let stepMinutes = 15
    private static let dayLength: TimeInterval = 24 * 3600

    public var dayHeight: CGFloat { hourHeight * 24 }

    /// The frame of an interval in a day that starts at `dayStart`. True to
    /// the minute: 15 minutes is a quarter of an hour tall, with a 1-point gap
    /// so back-to-back plans stay apart. Parts outside the day are cut off.
    public func rect(for interval: Interval, dayStart: Date,
                     column: Int = 0, columns: Int = 1, width: CGFloat) -> CGRect {
        let start = max(interval.start.timeIntervalSince(dayStart), 0)
        let end = min(interval.end.timeIntervalSince(dayStart), Self.dayLength)
        let y = CGFloat(start / 3600) * hourHeight
        let height = max(CGFloat((end - start) / 3600) * hourHeight - 1, 6)
        let columnWidth = width / CGFloat(max(columns, 1))
        let x = labelWidth + gap + columnWidth * CGFloat(column)
        return CGRect(x: x, y: y + 0.5, width: max(columnWidth - 2, 10), height: height)
    }

    /// A vertical drag distance as whole steps of 15 minutes.
    public func snappedMinutes(forDistance distance: CGFloat) -> Int {
        let raw = Double(distance / hourHeight) * 60
        let step = Double(Self.stepMinutes)
        return Int((raw / step).rounded()) * Self.stepMinutes
    }

    /// A shift in minutes kept so the whole occurrence stays inside the day.
    public func clamp(minutes: Int, start: Date, end: Date, dayStart: Date) -> Int {
        let duration = end.timeIntervalSince(start)
        let earliest = Int((dayStart.timeIntervalSince(start) / 60).rounded(.up))
        let latest = Int((dayStart.addingTimeInterval(Self.dayLength - duration).timeIntervalSince(start) / 60).rounded(.down))
        return min(max(minutes, earliest), latest)
    }

    /// Minutes after midnight under a point, rounded down to a quarter hour
    /// and never later than 23:00. Without a point: 09:00.
    public func minutes(atY y: CGFloat?) -> Int {
        let minutes = Int(((y ?? hourHeight * 9) / hourHeight) * 60)
        return min(max(minutes / Self.stepMinutes * Self.stepMinutes, 0), 23 * 60)
    }
}
