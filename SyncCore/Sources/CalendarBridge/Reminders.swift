import EventKit
import Foundation
import SyncCore

/// Reminders with a time for My day and the widget (stage 5, build 5E).
/// Access to reminders is separate from calendars: its own prompt and its
/// own Info.plist key, NSRemindersFullAccessUsageDescription (Apple,
/// "Accessing the event store").
extension CalendarBridge {

    public static var remindersAccess: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .notDetermined: return .notDetermined
        case .fullAccess: return .full
        case .writeOnly: return .writeOnly
        case .restricted: return .restricted
        case .denied: return .denied
        default: return .denied
        }
    }

    /// Shows the system prompt the first time, then reports the result.
    public func requestRemindersAccess() async -> CalendarAccess {
        _ = try? await store.requestFullAccessToReminders()
        return Self.remindersAccess
    }

    /// Incomplete reminders due between `from` and `to` that have a time of
    /// day. A reminder with only a date has no hour in its due date.
    public func reminders(from: Date, to: Date) async -> [ReminderItem] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: from, ending: to, calendars: nil)
        return await withCheckedContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { found in
                let items = (found ?? []).compactMap { reminder -> ReminderItem? in
                    guard var parts = reminder.dueDateComponents, parts.hour != nil else { return nil }
                    if parts.calendar == nil { parts.calendar = Calendar.current }
                    guard let due = parts.date else { return nil }
                    return ReminderItem(id: reminder.calendarItemIdentifier,
                                        title: reminder.title ?? "",
                                        due: due,
                                        listTitle: reminder.calendar?.title ?? "")
                }
                continuation.resume(returning: items.sorted { ($0.due, $0.title) < ($1.due, $1.title) })
            }
        }
    }

    /// A reminder dragged to a new time (build 6L). The due date moves, and
    /// by the same amount the start date (on iOS EventKit wants one whenever
    /// a due date is set; Apple, EKReminder.dueDateComponents) and alerts at
    /// a fixed time, so the alert still comes at the reminder's time. Alerts
    /// set relative to the due date follow it on their own. A floating
    /// reminder (no time zone) stays floating. A repeating one moves as in
    /// Reminders: the next one and the rest after it.
    public func moveReminder(id: String, to newDue: Date) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
              let due = reminder.dueDateComponents,
              let oldDue = Self.date(of: due)
        else { throw MoveError.notFound }
        let shift = newDue.timeIntervalSince(oldDue)
        reminder.dueDateComponents = Self.components(newDue, zone: due.timeZone)
        if let start = reminder.startDateComponents, let oldStart = Self.date(of: start) {
            reminder.startDateComponents = Self.components(oldStart.addingTimeInterval(shift), zone: start.timeZone)
        } else {
            reminder.startDateComponents = Self.components(newDue, zone: due.timeZone)
        }
        for alarm in reminder.alarms ?? [] {
            if let fixed = alarm.absoluteDate {
                alarm.absoluteDate = fixed.addingTimeInterval(shift)
            }
        }
        try store.save(reminder, commit: true)
    }

    /// The moment of a reminder's date, in its own zone or this device's.
    private static func date(of parts: DateComponents) -> Date? {
        var parts = parts
        if parts.calendar == nil { parts.calendar = Calendar(identifier: .gregorian) }
        if parts.calendar?.timeZone != parts.timeZone, let zone = parts.timeZone {
            parts.calendar?.timeZone = zone
        }
        return parts.date
    }

    /// Year to minute, in the Gregorian calendar EventKit requires for
    /// reminders (Apple: any other calendar raises an exception).
    private static func components(_ date: Date, zone: TimeZone?) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone ?? .current
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        parts.calendar = calendar
        parts.timeZone = zone
        return parts
    }

    /// "Mark as done": the reminder is completed in Reminders itself.
    public func completeReminder(id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw MoveError.notFound
        }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
    }
}
