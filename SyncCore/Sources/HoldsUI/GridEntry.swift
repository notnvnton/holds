import CoreGraphics
import Foundation
import SyncCore

/// An event placed in a day grid, with an id that belongs to the event, not
/// to its place in the list. With place numbers, deleting a plan handed each
/// later event the view of the one before it, and they slid into each other.
public struct GridEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let item: DayItem
    /// Zero-based column inside its group of overlapping events.
    public let column: Int
    /// How many columns its group needs; the event gets 1/columns of the width.
    public let columns: Int

    /// Lays out one day's events once, when they are read, so a redraw never
    /// lays them out again. All-day events are left out.
    public static func entries(for items: [DayItem]) -> [GridEntry] {
        var seen: [String: Int] = [:]
        return DayLayout.place(items).map { placed in
            let base = key(for: placed.item)
            // Two identical events still get two different ids.
            let count = seen[base, default: 0]
            seen[base] = count + 1
            return GridEntry(id: count == 0 ? base : "\(base)#\(count)", item: placed.item,
                             column: placed.column, columns: placed.columns)
        }
    }

    /// The same key the Mac grid uses: the event and the start of this
    /// occurrence when the event can be moved, otherwise what is known of it.
    public static func key(for item: DayItem) -> String {
        if let move = item.move {
            return "\(move.eventID)|\(move.occurrenceStart.timeIntervalSinceReferenceDate)"
        }
        return "\(item.eventID ?? item.title)|\(item.interval.start.timeIntervalSinceReferenceDate)"
            + "|\(item.interval.end.timeIntervalSinceReferenceDate)"
    }
}

extension GridMetrics {
    /// The width of one day's column in a grid of `days` days.
    public func dayWidth(total: CGFloat, days: Int) -> CGFloat {
        max((total - labelWidth - gap) / CGFloat(max(days, 1)), 20)
    }

    /// Where an event sits in a grid of several days.
    public func frame(for entry: GridEntry, dayStart: Date, dayIndex: Int, dayWidth: CGFloat) -> CGRect {
        rect(for: entry.item.interval, dayStart: dayStart, column: entry.column, columns: entry.columns,
             width: dayWidth)
            .offsetBy(dx: CGFloat(dayIndex) * dayWidth, dy: 0)
    }
}

/// Which event is under a tap. The events themselves take no touches: the
/// grid has one tap handler and works out the event from their frames, so
/// nothing on the events can get in the way of scrolling.
public struct GridHitMap: Equatable, Sendable {
    public struct Frame: Equatable, Sendable {
        public let id: String
        public let rect: CGRect
    }

    public let frames: [Frame]

    /// `days` holds each day's entries, in the order of `dayStarts`.
    public init(days: [[GridEntry]], dayStarts: [Date], metrics: GridMetrics, totalWidth: CGFloat) {
        let width = metrics.dayWidth(total: totalWidth, days: dayStarts.count)
        var frames: [Frame] = []
        for (index, start) in dayStarts.enumerated() where index < days.count {
            for entry in days[index] {
                frames.append(Frame(id: entry.id,
                                    rect: metrics.frame(for: entry, dayStart: start, dayIndex: index, dayWidth: width)))
            }
        }
        self.frames = frames
    }

    /// The event under a point. A short event is only a few points tall, so
    /// a tap just above or below it still counts, up to `slop` points away,
    /// when no event is right under the finger.
    public func id(at point: CGPoint, slop: CGFloat = 6) -> String? {
        if let hit = frames.last(where: { $0.rect.contains(point) }) {
            return hit.id
        }
        var best: (id: String, distance: CGFloat)?
        for frame in frames where point.x >= frame.rect.minX && point.x <= frame.rect.maxX {
            let distance = point.y < frame.rect.minY ? frame.rect.minY - point.y : point.y - frame.rect.maxY
            if distance <= slop, distance < (best?.distance ?? .infinity) {
                best = (frame.id, distance)
            }
        }
        return best?.id
    }
}
