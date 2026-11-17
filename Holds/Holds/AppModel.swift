import AppKit
import CalendarBridge
import EventKit
import Foundation
import Observation
import ServiceManagement
import SyncCore

struct CalendarInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
    let isWritable: Bool
}

/// A move or a deletion the person asked for, waiting out the undo countdown.
/// Nothing is written to the calendar until the countdown ends.
struct PendingMove: Equatable {
    let id = UUID()
    let title: String
    let info: MoveInfo
    /// nil means the plan is being deleted.
    let newStart: Date?
    let futureEvents: Bool
    let deadline: Date
}

/// A repeating plan is being moved or deleted: ask how far the change goes.
struct SeriesQuestion: Equatable {
    let title: String
    let info: MoveInfo
    /// nil means the plan is being deleted.
    let newStart: Date?
}

/// A new plan being named in the day view, not yet written anywhere.
struct DraftPlan: Equatable {
    let start: Date
    let end: Date
    let calendarID: String
    let calendarTitle: String
}

enum AccessState {
    case unknown, granted, denied
}

/// Holds the user's choices, keeps them in UserDefaults and runs one
/// SyncEngine built from them. Any change rebuilds the engine.
@Observable
@MainActor
final class AppModel {

    /// Until Holds replaces the n8n sync (stage 7), blocks are written only to
    /// a calendar with this name. Any other target runs as a dry run.
    static let testCalendarTitle = "Holds Test"
    static let timerChoices = [5, 15, 30, 60]
    static let daysAhead = 30

    private(set) var access: AccessState = .unknown
    private(set) var calendars: [CalendarInfo] = []
    private(set) var sourceIDs: Set<String>
    private(set) var targetID: String?
    private(set) var blockTitle: String
    private(set) var timerMinutes: Int
    private(set) var isPaused = false
    private(set) var launchAtLogin = false
    private(set) var setupMessage: String?
    private(set) var engine: SyncEngine?

    /// The day shown in the menu bar window, at midnight.
    private(set) var selectedDay = Calendar.current.startOfDay(for: Date())
    /// Personal plans once each, with their block status, plus work meetings.
    private(set) var dayItems: [DayItem] = []
    private(set) var dayError: String?

    static let undoSeconds: TimeInterval = 10
    private(set) var pendingMove: PendingMove?
    private(set) var seriesQuestion: SeriesQuestion?
    private(set) var moveMessage: String?
    private(set) var draft: DraftPlan?

    @ObservationIgnored private let bridge = CalendarBridge()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var calendarObserver: NSObjectProtocol?
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?
    @ObservationIgnored private var dayChangeObserver: NSObjectProtocol?

    private enum Keys {
        static let sources = "sourceCalendarIDs"
        static let target = "targetCalendarID"
        static let title = "blockTitle"
        static let timer = "timerMinutes"
    }

    init() {
        sourceIDs = Set(defaults.stringArray(forKey: Keys.sources) ?? [])
        targetID = defaults.string(forKey: Keys.target)
        blockTitle = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let savedTimer = defaults.integer(forKey: Keys.timer)
        timerMinutes = Self.timerChoices.contains(savedTimer) ? savedTimer : 5
        launchAtLogin = SMAppService.mainApp.status == .enabled
        // Quitting during the countdown means the person still wanted the move.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.commitPendingMove() }
        }
        // The date in the menu bar and "today" in the window follow midnight.
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let wasToday = Calendar.current.isDate(self.selectedDay, inSameDayAs: Date().addingTimeInterval(-3600))
                self.todayNumber = Calendar.current.component(.day, from: Date())
                if wasToday { self.showDay(Date()) }
            }
        }
        Task { await self.requestAccess() }
    }

    // MARK: State for the views

    var targetCalendar: CalendarInfo? {
        calendars.first { $0.id == targetID }
    }

    var isTestTarget: Bool {
        targetCalendar?.title == Self.testCalendarTitle
    }

    /// Selected personal calendars that exist on this Mac right now.
    var activeSourceIDs: [String] {
        calendars.map(\.id).filter { sourceIDs.contains($0) && $0 != targetID }
    }

    var isConfigured: Bool {
        access == .granted && targetCalendar != nil && !activeSourceIDs.isEmpty
    }

    /// A symbol for the menu bar when something needs attention; nil when all
    /// is well and the icon shows today's date instead.
    var menuBarAlertSymbol: String? {
        guard isConfigured, let engine else { return "calendar.badge.exclamationmark" }
        if engine.isPaused { return "pause.circle" }
        if engine.lastError != nil || engine.heldBackDeletes != nil { return "calendar.badge.exclamationmark" }
        return nil
    }

    /// Today's day of the month, refreshed at midnight.
    private(set) var todayNumber = Calendar.current.component(.day, from: Date())

    // MARK: Access

    func requestAccess() async {
        let granted = await bridge.requestAccess()
        access = granted ? .granted : .denied
        guard granted else {
            stopEngine()
            return
        }
        if calendarObserver == nil {
            calendarObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: bridge.store, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.reloadCalendars()
                    self?.reloadDay()
                }
            }
        }
        reloadCalendars()
        restartEngine()
        reloadDay()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    private func reloadCalendars() {
        calendars = bridge.calendars().map {
            CalendarInfo(
                id: $0.calendarIdentifier,
                title: $0.title,
                account: $0.source.title,
                isWritable: $0.allowsContentModifications
            )
        }
    }

    // MARK: Day view

    var isShowingToday: Bool {
        Calendar.current.isDateInToday(selectedDay)
    }

    func showDay(_ date: Date) {
        selectedDay = Calendar.current.startOfDay(for: date)
        reloadDay()
    }

    func shiftDay(by days: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: days, to: selectedDay) {
            showDay(date)
        }
    }

    /// Reads the selected day from the calendars. Cheap enough to run on every
    /// calendar change: it covers one day only.
    func reloadDay() {
        guard access == .granted, let targetID, targetCalendar != nil else {
            dayItems = []
            return
        }
        let start = selectedDay
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let sources = activeSourceIDs
        do {
            let snapshot = try bridge.snapshot(sourceIDs: sources, targetID: targetID, from: start, to: end)
            let settings = SyncSettings(
                blockTitle: blockTitle,
                visibleSourceIDs: Set(sources),
                windowStart: start,
                windowEnd: end
            )
            dayItems = DayModel.items(
                sources: snapshot.sources, target: snapshot.target, settings: settings, from: start, to: end)
            dayError = nil
        } catch {
            dayItems = []
            dayError = "\(error)"
        }
    }

    // MARK: Moving plans

    /// The plan being moved or deleted, during the question and the countdown.
    var movePreview: (info: MoveInfo, newStart: Date?)? {
        if let question = seriesQuestion { return (question.info, question.newStart) }
        if let move = pendingMove { return (move.info, move.newStart) }
        return nil
    }

    func requestMove(_ item: DayItem, to newStart: Date) {
        guard let info = item.move else { return }
        guard abs(newStart.timeIntervalSince(info.occurrenceStart)) >= 60 else { return }
        moveMessage = nil
        if info.isRecurring {
            seriesQuestion = SeriesQuestion(title: item.title, info: info, newStart: newStart)
        } else {
            startCountdown(title: item.title, info: info, newStart: newStart, futureEvents: false)
        }
    }

    func requestDelete(_ item: DayItem) {
        guard let info = item.move else { return }
        moveMessage = nil
        if info.isRecurring {
            seriesQuestion = SeriesQuestion(title: item.title, info: info, newStart: nil)
        } else {
            startCountdown(title: item.title, info: info, newStart: nil, futureEvents: false)
        }
    }

    /// nil means Cancel.
    func answerSeries(futureEvents: Bool?) {
        guard let question = seriesQuestion else { return }
        seriesQuestion = nil
        guard let futureEvents else { return }
        startCountdown(title: question.title, info: question.info, newStart: question.newStart, futureEvents: futureEvents)
    }

    func undoMove() {
        pendingMove = nil
    }

    func commitPendingMove() {
        guard let move = pendingMove else { return }
        pendingMove = nil
        do {
            if let newStart = move.newStart {
                try bridge.moveEvent(move.info, to: newStart, futureEvents: move.futureEvents)
            } else {
                try bridge.deleteEvent(move.info, futureEvents: move.futureEvents)
            }
            moveMessage = nil
        } catch {
            moveMessage = "\(error)"
        }
        reloadDay()
    }

    // MARK: New plans

    /// Personal calendars a new plan can go into, in the order of the list.
    var creatableCalendars: [CalendarInfo] {
        calendars.filter { sourceIDs.contains($0.id) && $0.id != targetID && $0.isWritable }
    }

    func startDraft(at start: Date, calendarID: String? = nil) {
        guard let calendar = creatableCalendars.first(where: { $0.id == calendarID }) ?? creatableCalendars.first
        else {
            moveMessage = "Choose a writable personal calendar in Settings to add plans."
            return
        }
        commitPendingMove()
        moveMessage = nil
        draft = DraftPlan(
            start: start, end: start.addingTimeInterval(3600),
            calendarID: calendar.id, calendarTitle: calendar.title)
    }

    func cancelDraft() {
        draft = nil
    }

    /// Changes the new plan's start and end, kept inside its day and at least
    /// 15 minutes long. Invalid combinations are ignored.
    func updateDraft(start: Date, end: Date) {
        guard let draft else { return }
        let dayStart = Calendar.current.startOfDay(for: draft.start)
        let dayEnd = dayStart.addingTimeInterval(24 * 3600)
        guard start >= dayStart, end <= dayEnd, end.timeIntervalSince(start) >= 15 * 60 else { return }
        self.draft = DraftPlan(start: start, end: end, calendarID: draft.calendarID, calendarTitle: draft.calendarTitle)
    }

    /// Moves the new plan to a new start, keeping its length.
    func moveDraft(to start: Date) {
        guard let draft else { return }
        let duration = draft.end.timeIntervalSince(draft.start)
        let dayStart = Calendar.current.startOfDay(for: draft.start)
        let latest = dayStart.addingTimeInterval(24 * 3600 - duration)
        let clamped = min(max(start, dayStart), latest)
        updateDraft(start: clamped, end: clamped.addingTimeInterval(duration))
    }

    /// Writes the new plan right away: typing a name and pressing Return is
    /// the confirmation. An empty name saves nothing.
    func saveDraft(title: String) {
        guard let draft else { return }
        self.draft = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            try bridge.createEvent(title: name, start: draft.start, end: draft.end, calendarID: draft.calendarID)
            moveMessage = nil
        } catch {
            moveMessage = "Couldn't add the plan: \(error)"
        }
        reloadDay()
    }

    private func startCountdown(title: String, info: MoveInfo, newStart: Date?, futureEvents: Bool) {
        // One move at a time: an earlier one still counting down is written now.
        commitPendingMove()
        let move = PendingMove(
            title: title, info: info, newStart: newStart, futureEvents: futureEvents,
            deadline: Date().addingTimeInterval(Self.undoSeconds))
        pendingMove = move
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoSeconds * 1_000_000_000))
            guard let self, self.pendingMove?.id == move.id else { return }
            self.commitPendingMove()
        }
    }

    /// Opens Calendar on the event when it can, otherwise just opens Calendar.
    func openInCalendar(_ item: DayItem) {
        if let id = item.move?.eventID,
           let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more"),
           NSWorkspace.shared.open(url) {
            return
        }
        openCalendarApp()
    }

    /// Opens Apple Calendar to compare with the full picture.
    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        }
    }

    // MARK: Settings

    func setTarget(_ id: String?) {
        targetID = id
        if let id { sourceIDs.remove(id) }
        save()
        restartEngine()
    }

    func setSource(_ id: String, on: Bool) {
        if on { sourceIDs.insert(id) } else { sourceIDs.remove(id) }
        save()
        restartEngine()
    }

    func setBlockTitle(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != blockTitle else { return }
        blockTitle = trimmed
        save()
        restartEngine()
    }

    func setTimer(_ minutes: Int) {
        guard Self.timerChoices.contains(minutes), minutes != timerMinutes else { return }
        timerMinutes = minutes
        save()
        restartEngine()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        engine?.setPaused(paused)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            setupMessage = nil
        } catch {
            setupMessage = "Couldn't change Open at login: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save() {
        defaults.set(Array(sourceIDs), forKey: Keys.sources)
        defaults.set(targetID, forKey: Keys.target)
        defaults.set(blockTitle, forKey: Keys.title)
        defaults.set(timerMinutes, forKey: Keys.timer)
    }

    // MARK: Engine

    private func restartEngine() {
        stopEngine()
        guard isConfigured, let targetID else { return }

        let config = EngineConfig(
            sourceIDs: activeSourceIDs,
            visibleSourceIDs: calendars.map(\.id).filter { $0 != targetID },
            targetID: targetID,
            blockTitle: blockTitle,
            days: Self.daysAhead,
            timerMinutes: timerMinutes,
            writes: isTestTarget
        )
        let newEngine = SyncEngine(bridge: bridge, config: config)
        newEngine.start()
        if isPaused { newEngine.setPaused(true) }
        engine = newEngine
        reloadDay()
    }

    private func stopEngine() {
        engine?.stop()
        engine = nil
    }
}
