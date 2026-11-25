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

/// A new name and time for an existing plan.
struct EditChange: Equatable {
    let title: String
    let start: Date
    let end: Date
}

/// A repeating plan is being moved, edited or deleted: ask how far it goes.
struct SeriesQuestion: Equatable {
    let title: String
    let info: MoveInfo
    /// nil means the plan is being deleted (unless `edit` is set).
    let newStart: Date?
    var edit: EditChange? = nil
}

/// A plan being created or edited in the day view, not yet written anywhere.
/// The two places a day grid is shown.
enum DraftSurface: Equatable {
    case menuBar, window
}

struct DraftPlan: Equatable {
    var start: Date
    var end: Date
    let calendarID: String
    let calendarTitle: String
    var title: String = ""
    /// Set when an existing plan is being edited.
    var editing: MoveInfo? = nil
}

enum AccessState {
    case unknown, granted, denied
}

/// How many days the big window shows at once.
enum WindowSpan: String, CaseIterable, Identifiable {
    case day = "Day"
    case threeDays = "3 Days"
    case week = "Week"

    var id: String { rawValue }

    /// Days moved by ‹ › and by a swipe.
    var step: Int {
        switch self {
        case .day: return 1
        case .threeDays: return 3
        case .week: return 7
        }
    }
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
    static let daysAhead = SyncWindow.daysAhead

    private(set) var access: AccessState = .unknown
    private(set) var calendars: [CalendarInfo] = []
    private(set) var sourceIDs: Set<String>
    private(set) var targetID: String?
    private(set) var blockTitle: String
    private(set) var timerMinutes: Int
    private(set) var isPaused = false
    /// Keep the Dock icon, with today's date, even when the big window is closed.
    private(set) var keepInDock = false
    /// "05" instead of "5" on the Dock icon. Read straight from UserDefaults
    /// by the icon and the quit popup, under the same key.
    private(set) var dayLeadingZero = false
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
    /// The grid the new plan or the edit was started in. Only that grid shows
    /// it; the other one sees the plan once it is added.
    private(set) var draftSurface: DraftSurface = .menuBar
    /// The plan being edited, if any. Kept apart from `draft`, which changes
    /// on every step of a drag: the grid reads only this, the editor reads `draft`.
    private(set) var draftEditing: MoveInfo?
    /// Counts new plans and edits, so the editor knows when to start a fresh name.
    private(set) var draftSerial = 0

    /// The big window keeps its own day and span, apart from the menu bar,
    /// which always opens on today.
    private(set) var windowAnchor = Calendar.current.startOfDay(for: Date())
    private(set) var windowSpan: WindowSpan = .week
    private(set) var windowItems: [Date: [DayItem]] = [:]
    private(set) var windowError: String?
    private(set) var isWindowOpen = false
    /// The small month in the Day view's side panel, and its days with plans.
    private(set) var panelMonth = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    private(set) var monthMarks: Set<Date> = []
    /// Set by the menu bar window while it is on screen.
    var isMenuOpen = false

    /// Quitting stops the sync, so it is confirmed first.
    private(set) var isAskingToQuit = false
    private(set) var quitConfirmed = false
    /// How this run started, shown in Activity to check login detection.
    var launchNote = ""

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
        static let span = "windowSpan"
        static let keepInDock = "keepInDock"
        static let dayLeadingZero = "dayLeadingZero"
    }

    init() {
        sourceIDs = Set(defaults.stringArray(forKey: Keys.sources) ?? [])
        targetID = defaults.string(forKey: Keys.target)
        blockTitle = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let savedTimer = defaults.integer(forKey: Keys.timer)
        timerMinutes = Self.timerChoices.contains(savedTimer) ? savedTimer : 5
        launchAtLogin = SMAppService.mainApp.status == .enabled
        windowSpan = WindowSpan(rawValue: defaults.string(forKey: Keys.span) ?? "") ?? .week
        keepInDock = defaults.bool(forKey: Keys.keepInDock)
        dayLeadingZero = defaults.bool(forKey: Keys.dayLeadingZero)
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
                DockIcon.showToday()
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
        // The big window follows every change the menu bar sees.
        defer { reloadWindow() }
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

    // MARK: Big window

    /// The days on screen in the big window, each at midnight.
    var windowDays: [Date] {
        let calendar = Calendar.current
        let first: Date
        switch windowSpan {
        case .day, .threeDays:
            first = windowAnchor
        case .week:
            first = calendar.dateInterval(of: .weekOfYear, for: windowAnchor)?.start ?? windowAnchor
        }
        return (0..<windowSpan.step).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    var windowShowsToday: Bool {
        windowDays.contains { Calendar.current.isDateInToday($0) }
    }

    func setWindowSpan(_ span: WindowSpan) {
        guard span != windowSpan else { return }
        windowSpan = span
        defaults.set(span.rawValue, forKey: Keys.span)
        reloadWindow()
    }

    func shiftWindow(by steps: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: steps * windowSpan.step, to: windowAnchor) {
            showWindowDay(date)
        }
    }

    func showWindowDay(_ date: Date, span: WindowSpan? = nil) {
        windowAnchor = Calendar.current.startOfDay(for: date)
        panelMonth = Calendar.current.dateInterval(of: .month, for: date)?.start ?? panelMonth
        if let span { setWindowSpan(span) }
        reloadWindow()
    }

    /// ‹ › in the side panel's month; the grid stays where it is.
    func shiftPanelMonth(by months: Int) {
        guard let month = Calendar.current.date(byAdding: .month, value: months, to: panelMonth) else { return }
        panelMonth = month
        reloadMonthMarks()
    }

    /// Days around the side panel's month that have personal plans.
    func reloadMonthMarks() {
        guard isWindowOpen, windowSpan == .day, access == .granted, let targetID, targetCalendar != nil else {
            monthMarks = []
            return
        }
        let calendar = Calendar.current
        guard let from = calendar.date(byAdding: .day, value: -7, to: panelMonth),
              let to = calendar.date(byAdding: .day, value: 45, to: panelMonth),
              let snapshot = try? bridge.snapshot(sourceIDs: activeSourceIDs, targetID: targetID, from: from, to: to)
        else { return }
        monthMarks = Set(snapshot.sources.filter { !$0.hasHoldsMarker }.map { calendar.startOfDay(for: $0.interval.start) })
    }

    /// Opens the big window, on a given day if one is passed.
    func openWindow(on day: Date? = nil) {
        if let day {
            windowAnchor = Calendar.current.startOfDay(for: day)
            panelMonth = Calendar.current.dateInterval(of: .month, for: day)?.start ?? panelMonth
        }
        CalendarWindowController.shared.show(model: self)
        // Already open: show the new day.
        reloadWindow()
    }

    func windowDidOpen() {
        isWindowOpen = true
        reloadWindow()
    }

    func windowDidClose() {
        isWindowOpen = false
    }

    /// Reads all days on screen with one calendar query.
    func reloadWindow() {
        guard isWindowOpen else { return }
        let calendar = Calendar.current
        let days = windowDays
        guard access == .granted, let targetID, targetCalendar != nil,
              let first = days.first, let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last)
        else {
            windowItems = [:]
            return
        }
        let sources = activeSourceIDs
        do {
            let snapshot = try bridge.snapshot(sourceIDs: sources, targetID: targetID, from: first, to: end)
            let settings = SyncSettings(
                blockTitle: blockTitle,
                visibleSourceIDs: Set(sources),
                windowStart: first,
                windowEnd: end
            )
            var result: [Date: [DayItem]] = [:]
            for day in days {
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                result[day] = DayModel.items(
                    sources: snapshot.sources, target: snapshot.target, settings: settings, from: day, to: next)
            }
            windowItems = result
            windowError = nil
            reloadMonthMarks()
        } catch {
            windowItems = [:]
            windowError = "\(error)"
        }
    }

    // MARK: Quitting

    /// Asked by the app before it quits. Shows the question where the person
    /// can see it: the open window or the menu bar window.
    func askToQuit() {
        isAskingToQuit = true
        if !isWindowOpen && !isMenuOpen { openWindow() }
    }

    func cancelQuit() {
        isAskingToQuit = false
    }

    /// The calendar a plan lives in, for the side panel.
    func calendarTitle(for item: DayItem) -> String? {
        guard let id = item.move?.calendarID, let info = calendars.first(where: { $0.id == id }) else { return nil }
        return info.account.isEmpty ? info.title : "\(info.title) · \(info.account)"
    }

    func confirmQuit() {
        quitConfirmed = true
        isAskingToQuit = false
        NSApp.terminate(nil)
    }


    // MARK: Moving plans

    /// The plan being moved or deleted, during the question and the countdown.
    var movePreview: (info: MoveInfo, newStart: Date?)? {
        if let question = seriesQuestion { return (question.info, question.edit?.start ?? question.newStart) }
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
        if let change = question.edit {
            applyEdit(question.info, change, futureEvents: futureEvents)
            return
        }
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

    func startDraft(at start: Date, calendarID: String? = nil, in surface: DraftSurface) {
        guard let calendar = creatableCalendars.first(where: { $0.id == calendarID }) ?? creatableCalendars.first
        else {
            moveMessage = "Choose a writable personal calendar in Settings to add plans."
            return
        }
        commitPendingMove()
        moveMessage = nil
        draftSurface = surface
        draftEditing = nil
        draftSerial += 1
        draft = DraftPlan(
            start: start, end: start.addingTimeInterval(3600),
            calendarID: calendar.id, calendarTitle: calendar.title)
    }

    func cancelDraft() {
        draft = nil
        draftEditing = nil
    }

    /// Opens the editor on an existing personal plan.
    func startEdit(_ item: DayItem, in surface: DraftSurface) {
        guard let info = item.move else { return }
        commitPendingMove()
        moveMessage = nil
        draftSurface = surface
        draftEditing = info
        draftSerial += 1
        let calendarTitle = calendars.first { $0.id == info.calendarID }?.title ?? ""
        draft = DraftPlan(
            start: info.occurrenceStart, end: info.occurrenceEnd,
            calendarID: info.calendarID, calendarTitle: calendarTitle,
            title: item.title, editing: info)
    }

    private func applyEdit(_ info: MoveInfo, _ change: EditChange, futureEvents: Bool) {
        do {
            try bridge.updateEvent(info, title: change.title, start: change.start, end: change.end, futureEvents: futureEvents)
            moveMessage = nil
        } catch {
            moveMessage = "\(error)"
        }
        reloadDay()
    }

    /// Changes the new plan's start and end, kept inside its day and at least
    /// 15 minutes long. Invalid combinations are ignored.
    func updateDraft(start: Date, end: Date) {
        guard let draft else { return }
        let dayStart = Calendar.current.startOfDay(for: draft.start)
        let dayEnd = dayStart.addingTimeInterval(24 * 3600)
        guard start >= dayStart, end <= dayEnd, end.timeIntervalSince(start) >= 15 * 60 else { return }
        // A drag reports every pointer move; only a new quarter hour is a change.
        guard start != draft.start || end != draft.end else { return }
        var changed = draft
        changed.start = start
        changed.end = end
        self.draft = changed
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

    /// Writes right away: pressing Save or Return is the confirmation. An
    /// empty name saves nothing. A repeating plan asks how far the edit goes.
    func saveDraft(title: String) {
        guard let draft else { return }
        self.draft = nil
        draftEditing = nil
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let info = draft.editing {
            let change = EditChange(title: name, start: draft.start, end: draft.end)
            if info.isRecurring {
                seriesQuestion = SeriesQuestion(title: name, info: info, newStart: nil, edit: change)
            } else {
                applyEdit(info, change, futureEvents: false)
            }
            return
        }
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
        // Work meetings carry "id|start"; Calendar wants the id alone.
        if let id = item.eventID?.split(separator: "|").first.map(String.init),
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

    func setKeepInDock(_ on: Bool) {
        keepInDock = on
        defaults.set(on, forKey: Keys.keepInDock)
        applyDockPolicy()
    }

    func setDayLeadingZero(_ on: Bool) {
        dayLeadingZero = on
        defaults.set(on, forKey: Keys.dayLeadingZero)
        if keepInDock || isWindowOpen { DockIcon.showToday() }
    }

    /// A Dock icon while the big window is open, or always if the person
    /// keeps Holds in the Dock. Otherwise Holds lives in the menu bar only.
    func applyDockPolicy() {
        if keepInDock || isWindowOpen {
            NSApp.setActivationPolicy(.regular)
            DockIcon.showToday()
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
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
