#if DEBUG && targetEnvironment(simulator)
import EventKit
import Foundation

/// App Store screenshots only: this file is compiled into Debug builds for the
/// simulator and never into a device or Release build.
///
///     xcrun simctl terminate booted de.ahodge.Holds
///     xcrun simctl launch booted de.ahodge.Holds -holdsDemoSeed YES
///
/// fills the local calendars "Personal" and "Work" (created if missing) with
/// invented plans and meetings for today and the next six days, and adds two
/// timed reminders, so no screenshot carries real calendar data. Running it
/// again replaces what it wrote before.
enum DemoSeed {
    static func runIfAsked() {
        guard UserDefaults.standard.bool(forKey: "holdsDemoSeed") else { return }
        Task { await seed() }
    }

    private typealias Item = (day: Int, start: String, end: String, title: String)

    private static let personal: [Item] = [
        (0, "07:30", "08:30", "Gym"), (0, "13:30", "14:30", "Lunch with Sam"), (0, "18:00", "19:30", "Dinner with friends"),
        (1, "12:00", "13:00", "Dentist"), (1, "17:30", "18:30", "School pickup"),
        (2, "08:00", "09:00", "Yoga"), (2, "16:00", "17:00", "Haircut"),
        (3, "13:00", "14:00", "Lunch"), (3, "19:00", "21:00", "Cinema"),
        (4, "07:30", "08:30", "Gym"), (4, "15:00", "16:00", "Parent teacher meeting"),
        (5, "10:00", "12:00", "Farmers market"), (6, "11:00", "13:00", "Brunch"),
    ]

    private static let work: [Item] = [
        (0, "09:30", "09:45", "Team standup"), (0, "11:00", "12:00", "Design review"), (0, "15:30", "16:30", "Quarterly planning"),
        (1, "09:30", "09:45", "Team standup"), (1, "10:00", "11:00", "1:1 with Maria"), (1, "14:00", "15:00", "Customer call"),
        (2, "09:30", "09:45", "Team standup"), (2, "11:00", "12:30", "Product workshop"),
        (3, "09:30", "09:45", "Team standup"), (3, "15:00", "16:00", "Launch review"),
        (4, "09:30", "09:45", "Team standup"), (4, "11:00", "11:30", "Weekly sync"),
    ]

    private static let reminders: [Item] = [
        (0, "17:00", "17:00", "Buy flowers"), (1, "08:30", "08:30", "Call the plumber"),
    ]

    private static func seed() async {
        let store = EKEventStore()
        do {
            guard try await store.requestFullAccessToEvents() else { return print("DemoSeed: no calendar access") }
            let today = Calendar.current.startOfDay(for: Date())
            let window = (today, Calendar.current.date(byAdding: .day, value: 8, to: today)!)

            for (title, items) in [("Personal", personal), ("Work", work)] {
                let calendar = try localCalendar(title, in: store)
                // Replace whatever an earlier run (or anything else) put in this demo calendar.
                let old = store.events(matching: store.predicateForEvents(withStart: window.0, end: window.1, calendars: [calendar]))
                for event in old { try store.remove(event, span: .thisEvent, commit: false) }
                for item in items {
                    let event = EKEvent(eventStore: store)
                    event.calendar = calendar
                    event.title = item.title
                    event.startDate = date(today, item.day, item.start)
                    event.endDate = date(today, item.day, item.end)
                    try store.save(event, span: .thisEvent, commit: false)
                }
            }
            try store.commit()

            if try await store.requestFullAccessToReminders(), let list = store.defaultCalendarForNewReminders() {
                let titles = Set(reminders.map(\.title))
                // EventKit calls back on its own queue: the closure is @Sendable so it
                // is not taken for main-actor code, and only identifiers cross over.
                let predicate = store.predicateForReminders(in: [list])
                let oldIDs: [String] = await withCheckedContinuation { done in
                    _ = store.fetchReminders(matching: predicate) { @Sendable found in
                        done.resume(returning: (found ?? []).filter { titles.contains($0.title ?? "") }.map(\.calendarItemIdentifier))
                    }
                }
                for id in oldIDs {
                    if let reminder = store.calendarItem(withIdentifier: id) as? EKReminder {
                        try store.remove(reminder, commit: false)
                    }
                }
                for item in reminders {
                    let reminder = EKReminder(eventStore: store)
                    reminder.calendar = list
                    reminder.title = item.title
                    reminder.dueDateComponents = Calendar.current.dateComponents(
                        [.year, .month, .day, .hour, .minute], from: date(today, item.day, item.start))
                    try store.save(reminder, commit: false)
                }
                try store.commit()
            }
            print("DemoSeed: done")
        } catch {
            print("DemoSeed: \(error)")
        }
    }

    /// The calendar with this title stored on the simulator itself, never a
    /// subscribed or account calendar.
    private static func localCalendar(_ title: String, in store: EKEventStore) throws -> EKCalendar {
        if let found = store.calendars(for: .event).first(where: {
            $0.title == title && $0.source.sourceType == .local && $0.allowsContentModifications
        }) { return found }
        guard let local = store.sources.first(where: { $0.sourceType == .local }) else {
            throw NSError(domain: "DemoSeed", code: 1, userInfo: [NSLocalizedDescriptionKey: "no local calendar source"])
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        calendar.source = local
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    private static func date(_ today: Date, _ day: Int, _ clock: String) -> Date {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        let base = Calendar.current.date(byAdding: .day, value: day, to: today)!
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: base)!
    }
}
#endif
