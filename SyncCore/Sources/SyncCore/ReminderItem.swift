import Foundation

/// A reminder with a time, shown in My day and the widget (stage 5, build
/// 5E, decision 2026-11-27 22:43). Only the person sees it: Holds never
/// blocks time for a reminder. Reminders without a time and completed ones
/// are not read at all.
public struct ReminderItem: Identifiable, Hashable, Sendable {
    /// The calendar item's identifier, to mark it done.
    public let id: String
    public let title: String
    public let due: Date
    /// The Reminders list it is in.
    public let listTitle: String

    public init(id: String, title: String, due: Date, listTitle: String) {
        self.id = id
        self.title = title
        self.due = due
        self.listTitle = listTitle
    }

    /// The same reminder at another time (build 6L: shown there while a
    /// move counts down, before it is written).
    public func moved(to newDue: Date) -> ReminderItem {
        ReminderItem(id: id, title: title, due: newDue, listTitle: listTitle)
    }

    /// The reminders due inside one day, in time order.
    public static func on(_ day: Date, in all: [ReminderItem], calendar: Calendar = .current) -> [ReminderItem] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return all.filter { $0.due >= start && $0.due < end }.sorted { ($0.due, $0.title) < ($1.due, $1.title) }
    }
}
