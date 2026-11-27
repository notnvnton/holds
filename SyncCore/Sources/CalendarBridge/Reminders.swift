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

    /// "Mark as done": the reminder is completed in Reminders itself.
    public func completeReminder(id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw MoveError.notFound
        }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
    }
}
