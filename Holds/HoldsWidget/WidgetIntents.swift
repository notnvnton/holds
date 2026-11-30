import AppIntents
import CalendarBridge
import SyncCore
import WidgetKit

// Build 6K, mockup S6kWidgetTap v2 ("ok" Anton 2026-11-29 12:46): the two
// buttons in the widget. They run in the widget itself; when `perform`
// returns, the system always reloads the widget (Apple, "Adding
// interactivity to widgets and Live Activities"), and that reload does not
// count against the daily budget. Neither shows up in Shortcuts.

/// The arrow by the date: nothing to do here, the reload that follows reads
/// Calendar and Reminders again (`WidgetReader`).
nonisolated struct WidgetRefreshIntent: AppIntent {
    static let title: LocalizedStringResource = "Read the day again"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        WidgetSnapshotStore.noteRefreshTap()
        WidgetSnapshotStore.noteFromWidget("Widget: read again on a tap")
        return .result()
    }
}

/// A reminder's circle: done in Reminders, as with "Mark as done" in Holds.
/// The row also leaves the stored day at once, so it goes even if the
/// widget can't read reminders itself.
nonisolated struct WidgetTickReminderIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark reminder as done"
    static let isDiscoverable = false

    @Parameter(title: "Reminder")
    var reminderID: String

    init() {}

    init(reminderID: String) {
        self.reminderID = reminderID
    }

    func perform() async throws -> some IntentResult {
        do {
            try CalendarBridge().completeReminder(id: reminderID)
            if let stored = WidgetSnapshotStore.load() {
                let left = stored.items.filter { $0.reminderID != reminderID }
                WidgetSnapshotStore.save(WidgetSnapshot(madeAt: stored.madeAt, items: left))
            }
            WidgetSnapshotStore.noteFromWidget("Widget: reminder marked as done")
        } catch {
            WidgetSnapshotStore.noteFromWidget("Widget: couldn't mark a reminder as done (\(error))")
        }
        return .result()
    }
}
