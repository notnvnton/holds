import CoreGraphics
import Foundation
import SyncCore

/// Build 6P (Anton 2026-11-30 11:38, screenshots 11:35 and 11:36): a
/// reminder at 13:30 lay on top of Lunch 13:30 to 14:30, on iPhone, in the
/// menu bar and in the Mac window. Events shared the width among themselves
/// (`DayLayout`) and reminders among themselves (`ReminderStack`), each
/// across the whole day. Now a reminder that meets an event shares the width
/// with it, the way two meetings at one time do.
///
/// Only groups that hold both an event and a reminder are laid out here.
/// Groups of events alone and of reminders alone keep their own layout, so
/// nothing that looked right before moves.
public enum DayShare {
    public struct Slot: Equatable, Sendable {
        public let column: Int
        public let columns: Int
    }

    /// `events`: each event's top and bottom in the grid. `reminders`: each
    /// reminder row's top; a row is `rowHeight` tall. Boxes that overlap,
    /// directly or through others, form a group. In a mixed group each box
    /// takes the leftmost column free at its top, in the order of their tops;
    /// at one top the longer box goes first, an event before a reminder.
    /// nil: the box is not in a mixed group.
    public static func slots(events: [(top: CGFloat, bottom: CGFloat)], reminders: [CGFloat],
                             rowHeight: CGFloat) -> (events: [Slot?], reminders: [Slot?]) {
        struct Box {
            let top: CGFloat
            let bottom: CGFloat
            let isReminder: Bool
            let index: Int
        }
        var boxes = events.enumerated().map { Box(top: $1.top, bottom: $1.bottom, isReminder: false, index: $0) }
        boxes += reminders.enumerated().map { Box(top: $1, bottom: $1 + rowHeight, isReminder: true, index: $0) }
        boxes.sort {
            if $0.top != $1.top { return $0.top < $1.top }
            if $0.bottom != $1.bottom { return $0.bottom > $1.bottom }
            if $0.isReminder != $1.isReminder { return !$0.isReminder }
            return $0.index < $1.index
        }
        var eventSlots = [Slot?](repeating: nil, count: events.count)
        var reminderSlots = [Slot?](repeating: nil, count: reminders.count)
        var start = 0
        while start < boxes.count {
            var end = start + 1
            var bottom = boxes[start].bottom
            while end < boxes.count, boxes[end].top < bottom {
                bottom = max(bottom, boxes[end].bottom)
                end += 1
            }
            let group = boxes[start..<end]
            if group.contains(where: \.isReminder), group.contains(where: { !$0.isReminder }) {
                var columnBottoms: [CGFloat] = []
                var columns: [Int] = []
                for box in group {
                    if let free = columnBottoms.firstIndex(where: { $0 <= box.top }) {
                        columnBottoms[free] = box.bottom
                        columns.append(free)
                    } else {
                        columnBottoms.append(box.bottom)
                        columns.append(columnBottoms.count - 1)
                    }
                }
                for (box, column) in zip(group, columns) {
                    let slot = Slot(column: column, columns: columnBottoms.count)
                    if box.isReminder { reminderSlots[box.index] = slot } else { eventSlots[box.index] = slot }
                }
            }
            start = end
        }
        return (eventSlots, reminderSlots)
    }
}

extension GridMetrics {
    /// Where a reminder's row starts in a day: at its time, kept inside the day.
    public func reminderTop(_ due: Date, dayStart: Date, rowHeight: CGFloat) -> CGFloat {
        min(max(CGFloat(due.timeIntervalSince(dayStart) / 3600) * hourHeight, 0), dayHeight - rowHeight) + 0.5
    }

    /// A day's events and reminders sharing the width (build 6P): the events
    /// with their columns, and each reminder's slot, nil where it stands
    /// apart from the events.
    public func share(entries: [GridEntry], reminderDues: [Date], rowHeight: CGFloat,
                      dayStart: Date) -> (entries: [GridEntry], reminders: [DayShare.Slot?]) {
        guard !entries.isEmpty, !reminderDues.isEmpty else {
            return (entries, [DayShare.Slot?](repeating: nil, count: reminderDues.count))
        }
        let spans = entries.map { entry -> (top: CGFloat, bottom: CGFloat) in
            let box = rect(for: entry.item.interval, dayStart: dayStart, width: 100)
            return (box.minY, box.maxY)
        }
        let tops = reminderDues.map { reminderTop($0, dayStart: dayStart, rowHeight: rowHeight) }
        let slots = DayShare.slots(events: spans, reminders: tops, rowHeight: rowHeight)
        let shared = zip(entries, slots.events).map { entry, slot in
            slot.map { GridEntry(id: entry.id, item: entry.item, column: $0.column, columns: $0.columns) } ?? entry
        }
        return (shared, slots.reminders)
    }
}
