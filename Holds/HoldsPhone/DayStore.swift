import Foundation
import HoldsUI
import Observation
import SyncCore

/// One day of My day: its events, laid out once when they are read. Each
/// page watches only its own days, so the sync status, the log or another
/// day changing never redraws it.
@Observable
final class DayBox {
    let day: Date
    private(set) var items: [DayItem] = []
    private(set) var entries: [GridEntry] = []
    /// Reminders with a time on this day, when they are switched on (build 5E).
    private(set) var reminders: [ReminderItem] = []
    private(set) var isLoaded = false

    init(day: Date) {
        self.day = day
    }

    /// A personal plan on this day, for the dot in Month.
    var hasPersonalPlan: Bool {
        items.contains { if case .personal = $0.kind { return true } else { return false } }
    }

    func setReminders(_ new: [ReminderItem]) {
        guard new != reminders else { return }
        reminders = new
    }

    /// Build 6P: the events with the columns they keep when reminders stand
    /// beside them, for a grid drawn with `metrics`.
    func sharedEntries(_ metrics: GridMetrics) -> [GridEntry] {
        metrics.share(entries: entries, reminderDues: reminders.map(\.due), rowHeight: ReminderLook.chipHeight,
                      dayStart: day).entries
    }

    func set(_ new: [DayItem]) {
        if !isLoaded { isLoaded = true }
        guard new != items else { return }
        items = new
        entries = GridEntry.entries(for: new)
    }
}

/// The plan being moved or deleted while the undo countdown runs, so the grid
/// can draw it as an outline at its old place and, for a move, at its new one.
/// Only the events layer watches it.
@Observable
final class ChangeMark {
    private(set) var info: MoveInfo?
    private(set) var newStart: Date?
    /// Set by an edit from the editor, which may change the length and the
    /// title too (build E). A move keeps both.
    private(set) var newEnd: Date?
    private(set) var newTitle: String?

    func set(_ info: MoveInfo?, newStart: Date?, newEnd: Date? = nil, newTitle: String? = nil) {
        if self.info != info { self.info = info }
        if self.newStart != newStart { self.newStart = newStart }
        if self.newEnd != newEnd { self.newEnd = newEnd }
        if self.newTitle != newTitle { self.newTitle = newTitle }
    }
}

/// Reminders ticked a moment ago (build 5F): drawn with a check until they
/// are written as done, so a second tap can still undo it. Only the reminder
/// rows and the reminder sheet watch it.
@Observable
final class ReminderTicks {
    private(set) var ids: Set<String> = []

    func isOn(_ id: String) -> Bool {
        ids.contains(id)
    }

    func set(_ id: String, on: Bool) {
        if on { ids.insert(id) } else { ids.remove(id) }
    }
}

/// Where the person works, from the last Google read, for the row above
/// each day and the day list in Month. Only those watch it.
@Observable
final class PlaceBook {
    private(set) var all: [WorkPlace] = []

    func set(_ new: [WorkPlace]) {
        if new != all { all = new }
    }

    func on(_ day: Date) -> [WorkPlace] {
        all.isEmpty ? [] : WorkPlace.on(day, all)
    }
}

/// The days My day has read, kept while they are near the page on screen.
final class DayStore {
    /// Reads a stretch of days from the calendars. nil when the read failed:
    /// then the days keep what they had, because an empty answer is not "no events".
    var loader: ((Date, Date) -> [DayItem]?)?
    let changing = ChangeMark()
    let places = PlaceBook()
    /// A tap on a reminder in the grid or the month list (build 5E).
    var openReminder: ((ReminderItem) -> Void)?
    /// A tap on a reminder's circle: done, or undone within 0.6 s (build 5F).
    var tickReminder: ((ReminderItem) -> Void)?
    /// A reminder dragged to a new time (build 6L).
    var moveReminder: ((ReminderItem, Date) -> Void)?
    let ticks = ReminderTicks()
    /// Every reminder read, split onto the days as they are shown.
    private var reminders: [ReminderItem] = []

    private var boxes: [Date: DayBox] = [:]
    private var reloadScheduled = false

    /// The day's box. A new one is read on the next turn of the run loop, so
    /// the pager asking for a neighbour never waits for the calendars.
    func box(for date: Date) -> DayBox {
        let day = Calendar.current.startOfDay(for: date)
        if let box = boxes[day] { return box }
        let box = DayBox(day: day)
        box.setReminders(ReminderItem.on(day, in: reminders))
        boxes[day] = box
        Task { @MainActor [weak self] in self?.loadIfNeeded(box) }
        return box
    }

    /// Reads these days right away: the first page needs its events to pick
    /// the hour it opens on.
    func loadNow(_ days: [Date]) {
        for day in days { loadIfNeeded(box(for: day)) }
    }

    /// The 42 days of a month grid, read with one query instead of 42.
    func monthBoxes(_ days: [Date]) -> [DayBox] {
        let calendar = Calendar.current
        let boxes = days.map { box(for: $0) }
        guard let first = boxes.first?.day, let last = boxes.last?.day,
              let end = calendar.date(byAdding: .day, value: 1, to: last),
              let items = loader?(first, end)
        else { return boxes }
        for box in boxes {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: box.day) ?? box.day.addingTimeInterval(86_400)
            box.set(items.filter { $0.interval.overlaps(start: box.day, end: dayEnd) })
        }
        return boxes
    }

    /// New reminders, or none once they are switched off (build 5E).
    func setReminders(_ new: [ReminderItem]) {
        reminders = new
        for (day, box) in boxes {
            box.setReminders(ReminderItem.on(day, in: new))
        }
    }

    /// After any calendar change. Bursts of changes are read once.
    func reloadAll() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            reloadScheduled = false
            reloadEverything()
        }
    }

    /// Forgets days far from the one on screen. Views still showing a day
    /// hold its box themselves.
    func prune(around date: Date) {
        let keep: TimeInterval = 45 * 86_400
        boxes = boxes.filter { abs($0.key.timeIntervalSince(date)) <= keep }
    }

    /// One read for the whole stretch the boxes cover, then split by day.
    private func reloadEverything() {
        let calendar = Calendar.current
        let days = boxes.keys.sorted()
        guard let first = days.first, let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last),
              let items = loader?(first, end)
        else { return }
        for day in days {
            guard let box = boxes[day] else { continue }
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            box.set(items.filter { $0.interval.overlaps(start: day, end: dayEnd) })
        }
    }

    private func loadIfNeeded(_ box: DayBox) {
        if !box.isLoaded { load(box) }
    }

    private func load(_ box: DayBox) {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: box.day) ?? box.day.addingTimeInterval(86_400)
        guard let items = loader?(box.day, end) else { return }
        box.set(items)
    }
}
