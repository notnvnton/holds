import AppKit
import CalendarBridge
import EventKit
import Foundation
import GoogleCalendar
import HoldsUI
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
    /// Set when a reminder is moving (build 6L); `info` then only carries
    /// its old time, for the pill's wording.
    var reminder: ReminderItem? = nil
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
    /// How often it repeats, in words (mockup S10hRepeatTitle).
    var repeats: RepeatPattern? = nil
}

/// A plan being created or edited in the day view, not yet written anywhere.
/// The two places a day grid is shown.
enum DraftSurface: Equatable {
    case menuBar, window
}

struct DraftPlan: Equatable {
    var start: Date
    var end: Date
    var calendarID: String
    var calendarTitle: String
    var title: String = ""
    /// Set when an existing plan is being edited.
    var editing: MoveInfo? = nil
}

/// "Where should new plans go?", with the plan that waits for the answer.
struct NewPlanAsk: Equatable {
    let question: NewPlanQuestion
    let start: Date
    let surface: DraftSurface
}

enum AccessState {
    case unknown, granted, denied
}

/// What the big window shows: one, three or seven days on the hour grid, or
/// a month (build M).
enum WindowSpan: String, CaseIterable, Identifiable {
    case day = "Day"
    case threeDays = "3 Days"
    case week = "Week"
    case month = "Month"

    var id: String { rawValue }

    /// Days moved by ‹ › and by a swipe. Month moves by a month instead.
    var step: Int {
        switch self {
        case .day: return 1
        case .threeDays: return 3
        case .week: return 7
        case .month: return 0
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
    /// Build 6V: the personal calendars as sources with their own keys, and
    /// how each one is found on this Mac.
    private(set) var book = SourceBook()
    private(set) var sourceStates: [String: SourceState] = [:]
    /// "Which “Home” do you mean?" or "Pick a calendar for …".
    private(set) var sourceQuestion: SourceQuestion?
    @ObservationIgnored private var dismissedQuestions: Set<String> = []
    /// The calendar new plans go to.
    private(set) var newPlans = NewPlanDefault()
    /// The person unticked that calendar: asked in Settings for another one.
    private(set) var turnOffQuestion: NewPlanQuestion?
    @ObservationIgnored private var turnOffKey: String?
    /// Calendars ticked since Holds started. While someone ticks their way
    /// down the list, the first tick says nothing about where plans should go.
    @ObservationIgnored private var freshTicks: Set<String> = []
    /// False until the book is read, or moved over from the old list of ids.
    @ObservationIgnored private var bookReady = false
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
    /// The Google account on this Mac: answers invitations, and takes the
    /// blocks when it shows the same work calendar as this Mac.
    let google: GoogleAccount
    /// Blocks Google has after the last pass through it: a plan shows as
    /// blocked before this Mac's calendar fetches them.
    @ObservationIgnored private var googleBlocks: Set<Interval> = []
    @ObservationIgnored private var googleTimer: Timer?

    /// The day shown in the menu bar window, at midnight.
    private(set) var selectedDay = Calendar.current.startOfDay(for: Date())
    /// Personal plans once each, with their block status, plus work meetings.
    private(set) var dayItems: [DayItem] = []
    /// Build 10A.2: answers sent from Holds, shown until the calendar on this
    /// Mac catches up.
    @ObservationIgnored private var answerOverrides = AnswerOverrides()
    private(set) var dayError: String?

    static let undoSeconds: TimeInterval = 10
    private(set) var pendingMove: PendingMove?
    private(set) var seriesQuestion: SeriesQuestion?
    private(set) var moveMessage: String?
    private(set) var draft: DraftPlan?
    /// Shown in the grid the plan was started in, before its editor.
    private(set) var newPlanAsk: NewPlanAsk?
    /// The grid the new plan or the edit was started in. Only that grid shows
    /// it; the other one sees the plan once it is added.
    private(set) var draftSurface: DraftSurface = .menuBar
    /// The plan being edited, if any. Kept apart from `draft`, which changes
    /// on every step of a drag: the grid reads only this, the editor reads `draft`.
    private(set) var draftEditing: MoveInfo?
    /// Counts new plans and edits, so the editor knows when to start a fresh name.
    private(set) var draftSerial = 0
    /// Stage 6, first build: the card next to a clicked plan or meeting, with
    /// what the iPhone's details screen shows. One at a time, in one grid.
    private(set) var details: EventDetails?
    private(set) var detailsSurface: DraftSurface = .window
    /// Build 6D.2: the card of a clicked reminder, in place of a plan's card,
    /// in the same grid (`detailsSurface`). One card at a time.
    private(set) var reminderCard: ReminderItem?

    /// The big window keeps its own day and span, apart from the menu bar,
    /// which always opens on today.
    private(set) var windowAnchor = Calendar.current.startOfDay(for: Date())
    private(set) var windowSpan: WindowSpan = .week
    private(set) var windowItems: [Date: [DayItem]] = [:]
    /// Where the person works, from the last Google read: empty without the
    /// sign-in or once that read is too old to trust.
    private(set) var places: [WorkPlace] = []
    /// Where each all-day chip stands, for its card's arrow. Not watched.
    @ObservationIgnored private(set) var allDayFrames = AllDayChipFrames()
    private(set) var windowError: String?
    private(set) var isWindowOpen = false
    /// Build M: the first day of the week in Month, Week and the small month,
    /// and week numbers in Month. Same keys as on iPhone (`WeekPrefs`).
    private(set) var weekStart: WeekStart = WeekPrefs.start()
    private(set) var showWeekNumbers = WeekPrefs.showsNumbers()
    /// What gets no block, as on iPhone. Shared through iCloud.
    private(set) var skipAllDay: Bool
    private(set) var skipFree: Bool
    private(set) var skipDeclined: Bool
    /// "Use your iPhone setup?": the setup in iCloud, while this Mac has none.
    private(set) var setupOffer: SharedSetup?
    /// When this Mac last sent or took the shared setup: "Settings synced 11:42".
    private(set) var settingsSyncedAt: Date?
    @ObservationIgnored private let cloud = SetupCloud()
    /// The work calendar by name, as shared. Kept when it is not on this Mac.
    @ObservationIgnored private var sharedTarget: String?
    @ObservationIgnored private var targetMark: WorkCalendarMark?
    @ObservationIgnored private var targetCameBack = false
    /// Is there a network at all.
    let connection = Connection()
    /// "Use iPhone setup" before the calendars could be read.
    @ObservationIgnored private var pendingSetup: SharedSetup?
    /// True while a setup from iCloud is put in place: nothing is sent back then.
    @ObservationIgnored private var applyingSetup = false
    /// "Not now" on a Mac with its own setup: asked again at the next start.
    @ObservationIgnored private var offerPostponed = false
    /// The small month in the Day view's side panel, and its days with plans.
    private(set) var panelMonth = Calendar.current.dateInterval(of: .month, for: Date())?.start ?? Date()
    /// Build 6D, mockup S6dMacReminders: reminders with a time in the menu
    /// bar and the window, as on iPhone. Off until the person turns it on in
    /// Settings, which asks for access then. Kept on this Mac only: access to
    /// Reminders is given per device.
    private(set) var showReminders: Bool
    /// Holds notifies before work meetings. Off until the person turns it on,
    /// which asks for permission then; kept on this Mac only, as permission is.
    private(set) var notifiesMeetings: Bool
    /// The system does not let Holds notify: Settings says so.
    private(set) var notificationsRefused = false
    /// The card that offers it was answered, or the switch was used.
    private(set) var notificationsOffered: Bool
    /// Google was read since the yes became due: only then is the number of
    /// blocks to add right.
    private(set) var isGoogleCounted = false
    @ObservationIgnored private let notifier = MeetingNotifier()
    /// A tapped notification waiting for Google's read to find its meeting.
    @ObservationIgnored private var meetingToOpen: (eventID: String, start: Date, until: Date)?
    /// The meeting of a tapped notification, until the window's grid has
    /// opened its card.
    private(set) var meetingToShow: DayItem?
    /// The reminders read, by the day they are due, each day at midnight.
    private(set) var reminderDays: [Date: [ReminderItem]] = [:]
    /// Reminders ticked in the last 0.6 s: drawn with a check until written.
    private(set) var tickedReminders: Set<String> = []
    @ObservationIgnored private var tickTasks: [String: Task<Void, Never>] = [:]
    private(set) var monthMarks: Set<Date> = []
    /// Set by the menu bar window while it is on screen.
    var isMenuOpen = false {
        // A question asked in the menu goes with it when the menu closes.
        didSet {
            if !isMenuOpen, quitPlace == .menu { quitPlace = nil }
            if isMenuOpen, !oldValue { refreshOnOpen() }
        }
    }
    /// Build 10A.2c: when an open last asked the calendars to fetch.
    @ObservationIgnored private var lastOpenRefresh = Date.distantPast

    /// Quitting stops the sync, so it is confirmed first.
    /// Where "Quit Holds?" shows: only where Quit was asked for (build D1.1,
    /// Anton 2026-11-28 18:02: with the window and the menu both open, the
    /// question showed in both). The menu wins while it is open, because its
    /// Quit button is the one that was pressed; Cmd+Q in the window closes
    /// the menu first.
    enum QuitPlace { case menu, window }
    private(set) var quitPlace: QuitPlace?
    var isAskingToQuit: Bool { quitPlace != nil }
    private(set) var quitConfirmed = false
    /// How this run started, copied with the sync log (build D1) to check login detection.
    var launchNote = ""

    @ObservationIgnored private let bridge = CalendarBridge()
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var calendarObserver: NSObjectProtocol?
    @ObservationIgnored private var storeReloadGate: Task<Void, Never>?
    @ObservationIgnored private var storeReloadPending = false
    @ObservationIgnored private var terminateObserver: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var dayChangeObserver: NSObjectProtocol?

    private enum Keys {
        static let sources = "sourceCalendarIDs"
        static let book = "sourceBook"
        static let target = "targetCalendarID"
        static let title = "blockTitle"
        static let timer = "timerMinutes"
        static let span = "windowSpan"
        static let keepInDock = "keepInDock"
        static let dayLeadingZero = "dayLeadingZero"
        /// The same key as on iPhone.
        static let showReminders = "showReminders"
        static let notifiesMeetings = "notifiesWorkMeetings"
        static let notificationsOffered = "workNotificationsOffered"
        /// Build 6G, the same keys as on iPhone.
        static let skipAllDay = "skipAllDay"
        static let skipFree = "skipFree"
        static let skipDeclined = "skipDeclined"
        static let sharedTarget = "sharedTargetTitle"
        static let setupJoined = "setupJoined"
        static let setupStamp = "setupStamp"
        static let setupFresh = "setupFresh"
        static let setupSynced = "setupSyncedAt"
        /// The work calendar's name here when last read, to notice a rename.
        static let targetSeen = "targetTitleSeen"
        static let targetMark = "workCalendarMark"
        static let blocksWait = "blocksWaitFor"
        static let mainCalendar = "googleMainCalendarID"
        /// The same key as on iPhone.
        static let paused = "paused"
        /// The work calendar here was picked by hand: no calendar here has the shared name.
        static let targetPicked = "targetPicked"
        static let newPlans = "newPlanDefault"
    }

    init() {
        google = GoogleAccount(config: GoogleClientConfig.bundled())
        let savedBook = defaults.data(forKey: Keys.book).flatMap { try? JSONDecoder().decode(SourceBook.self, from: $0) }
        book = savedBook ?? SourceBook()
        bookReady = savedBook != nil
        targetID = defaults.string(forKey: Keys.target)
        newPlans = defaults.data(forKey: Keys.newPlans).flatMap { try? JSONDecoder().decode(NewPlanDefault.self, from: $0) } ?? NewPlanDefault()
        blockTitle = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let savedTimer = defaults.integer(forKey: Keys.timer)
        timerMinutes = Self.timerChoices.contains(savedTimer) ? savedTimer : 5
        launchAtLogin = SMAppService.mainApp.status == .enabled
        windowSpan = WindowSpan(rawValue: defaults.string(forKey: Keys.span) ?? "") ?? .week
        keepInDock = defaults.bool(forKey: Keys.keepInDock)
        dayLeadingZero = defaults.bool(forKey: Keys.dayLeadingZero)
        showReminders = defaults.bool(forKey: Keys.showReminders)
        notifiesMeetings = defaults.bool(forKey: Keys.notifiesMeetings)
        notificationsOffered = defaults.bool(forKey: Keys.notificationsOffered)
        skipAllDay = defaults.object(forKey: Keys.skipAllDay) as? Bool ?? true
        skipFree = defaults.object(forKey: Keys.skipFree) as? Bool ?? true
        skipDeclined = defaults.object(forKey: Keys.skipDeclined) as? Bool ?? true
        sharedTarget = defaults.string(forKey: Keys.sharedTarget)
        settingsSyncedAt = defaults.object(forKey: Keys.setupSynced) as? Date
        targetMark = defaults.data(forKey: Keys.targetMark).flatMap { try? JSONDecoder().decode(WorkCalendarMark.self, from: $0) }
        blocksWaitFor = defaults.string(forKey: Keys.blocksWait)
        foundOnDeviceID = defaults.string(forKey: Keys.mainCalendar)
        // Kept through a restart: after "Remove all blocks" a fresh start
        // would put every block back.
        isPaused = defaults.bool(forKey: Keys.paused)
        startConnection()
        startNotifications()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                Task { await self.refreshNotificationAccess() }
            }
        }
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
                self.reloadReminders()
            }
        }
        // Build 6G: the shared setup, also before the calendars can be read,
        // so "Use your iPhone setup?" can show on a new Mac.
        cloud.onChange = { [weak self] remote in
            self?.refreshCloudState()
            self?.syncSetup(remote)
            self?.syncNewPlans()
        }
        cloud.start()
        refreshCloudState()
        syncSetup()
        Task { await self.requestAccess() }
    }

    // MARK: State for the views

    var targetCalendar: CalendarInfo? {
        calendars.first { $0.id == targetID }
    }

    /// Stage 7, build 7A (Anton 2026-11-29 22:03): Holds writes blocks to
    /// the work calendar chosen, any name. Until then only "Holds Test".
    var writesBlocks: Bool {
        hasWorkCalendar
    }

    /// This Mac has no copy of the work calendar, and the person chose the
    /// Google account to be it. A calendar on the device always comes first.
    var worksOnlyInGoogle: Bool {
        targetCalendar == nil && google.hasWorkAccount
    }

    var hasWorkCalendar: Bool {
        targetCalendar != nil || worksOnlyInGoogle
    }

    /// The device calendar to read work meetings from; nil with none.
    private var readTargetID: String? {
        targetCalendar?.id
    }

    /// Without a device copy the last read from Google stays on screen longer.
    private var meetingsMaxAge: TimeInterval {
        worksOnlyInGoogle ? WorkMeetings.aloneMaxAge : WorkMeetings.maxAge
    }

    /// What the engine keeps its own notes under when no device calendar
    /// gives it a name.
    private static let googleTargetID = "google-primary"

    static let deviceName = "Mac"

    /// Calendars on this Mac that are linked to a source.
    var sourceIDs: Set<String> {
        Set(book.linkedCalendarIDs(sourceStates))
    }

    /// Selected personal calendars that exist on this Mac right now.
    var activeSourceIDs: [String] {
        calendars.map(\.id).filter { sourceIDs.contains($0) && $0 != targetID }
    }

    /// Calendar id to the key of its source, for the markers.
    var sourceKeys: [String: String] {
        book.keysByCalendar(sourceStates)
    }

    /// The keys of `activeSourceIDs`: what the read events carry.
    var activeKeys: [String] {
        activeSourceIDs.compactMap { sourceKeys[$0] }
    }

    /// Sources with no calendar on this Mac, for Settings.
    var unlinkedSources: [SourceEntry] {
        book.unlinked(sourceStates)
    }

    private var localCalendars: [LocalCalendar] {
        calendars.map { LocalCalendar(id: $0.id, title: $0.title) }
    }

    /// Build 6R: the work calendar named in iCloud is looked for among the
    /// calendars Holds can write to first; only with none of that name does
    /// it fall back to all of them, as before.
    private func targetCandidates(for title: String?) -> [LocalCalendar] {
        let writable = calendars.filter(\.isWritable).map { LocalCalendar(id: $0.id, title: $0.title) }
        guard let title, writable.contains(where: { SourceBook.sameName($0.title, title) }) else { return localCalendars }
        return writable
    }

    // MARK: Sources (build 6V)

    /// Finds every source on this Mac again. Moves the old list of
    /// calendar ids over once, and restarts the sync when what was found changes.
    private func updateSources() {
        guard access == .granted, !calendars.isEmpty else { return }
        if !bookReady {
            book = SourceBook.migrated(from: defaults.stringArray(forKey: Keys.sources) ?? [],
                                       calendars: localCalendars, targetID: targetID, device: Self.deviceName)
            bookReady = true
            saveBook()
        }
        findReturnedTarget()
        let states = book.states(calendars: localCalendars, targetID: targetID)
        if book.adopt(states, calendars: localCalendars, device: Self.deviceName) { saveBook() }
        let changed = states != sourceStates
        sourceStates = states
        if changed, engine != nil { restartEngine() }
        refreshQuestion()
        // Build 6G: a work calendar renamed here keeps the shared name in step.
        if let title = targetCalendar?.title {
            let seen = defaults.string(forKey: Keys.targetSeen)
            if seen != title {
                if let renamed = SharedSetup.renamedTarget(seen: seen, now: title, shared: sharedTarget,
                                                           picked: defaults.bool(forKey: Keys.targetPicked)) {
                    setSharedTarget(renamed)
                }
                defaults.set(title, forKey: Keys.targetSeen)
            }
        }
        if let setup = pendingSetup {
            pendingSetup = nil
            applySetup(setup)
        } else {
            syncSetup()
        }
        // A choice made on another device while Holds was not running comes
        // with no notice: it is read here.
        syncNewPlans()
    }

    /// The same-name question waits here until a screen shows it. A pick
    /// the person asked for stays until answered.
    private func refreshQuestion() {
        if let current = sourceQuestion, current.mode == .pick { return }
        let waiting = book.entries.sorted { $0.key < $1.key }.first { entry in
            if case .choose? = sourceStates[entry.key] { return !dismissedQuestions.contains(entry.key) }
            return false
        }
        sourceQuestion = waiting.map { question(for: $0) }
    }

    func question(for entry: SourceEntry) -> SourceQuestion {
        SourceQuestion.make(for: entry, state: sourceStates[entry.key], calendars: localCalendars,
                            linkedIDs: sourceIDs, targetID: targetID, device: Self.deviceName)
    }

    /// "Pick a calendar for …" next to a source not found here.
    func askAbout(_ entry: SourceEntry) {
        dismissedQuestions.remove(entry.key)
        sourceQuestion = question(for: entry)
    }

    /// "Use this one", or "None of these" with nil.
    func answer(_ question: SourceQuestion, calendarID: String?) {
        if let calendarID {
            book.link(question.key, to: calendarID)
        } else {
            book.markNotHere(question.key)
        }
        sourceQuestion = nil
        commitSources()
    }

    /// Cancel: asked again the next time Holds starts.
    func dismissSourceQuestion() {
        if let question = sourceQuestion { dismissedQuestions.insert(question.key) }
        sourceQuestion = nil
    }

    /// "Remove …": gone on every device, and its blocks are cleared.
    func removeSource(_ entry: SourceEntry) {
        book.remove(entry.key)
        commitSources()
    }

    // MARK: Where new plans go

    var newPlanSources: NewPlanSources {
        NewPlanSources(book: book, states: sourceStates, writable: creatableCalendars.map(\.id))
    }

    /// nil: not chosen yet, or nothing here can take a plan.
    var newPlanCalendar: CalendarInfo? {
        guard case .calendar(let item) = newPlans.place(in: newPlanSources) else { return nil }
        return calendars.first { $0.id == item.calendarID }
    }

    var asksForNewPlans: Bool { newPlans.place(in: newPlanSources) == .ask }

    var showsNewPlans: Bool { newPlans.showsInSettings(newPlanSources) }

    /// The calendar chosen for all devices, while this one doesn't have it.
    var missingNewPlanTitle: String? {
        guard let key = newPlans.missingKey(in: newPlanSources) else { return nil }
        return book.entries.first { $0.key == key }?.displayTitle
    }

    var newPlanNote: String {
        NewPlanText.note(chosen: newPlanCalendar?.title, missing: missingNewPlanTitle, on: Self.deviceName)
    }

    private var newPlanQuestion: NewPlanQuestion {
        let reason: NewPlanQuestion.Reason
        if let title = missingNewPlanTitle { reason = .missing(title) } else { reason = .first }
        return NewPlanQuestion(reason: reason, items: newPlanSources.here)
    }

    func chooseNewPlans(_ calendarID: String) {
        guard let key = sourceKeys[calendarID] else { return }
        newPlans.choose(key, in: newPlanSources, device: Self.deviceName)
        keepNewPlans()
    }

    /// True when unticking has to wait for an answer first.
    private func asksBeforeTurningOff(_ key: String) -> Bool {
        guard let items = newPlans.askBeforeRemoving(key, in: newPlanSources) else { return false }
        turnOffKey = key
        let title = book.entries.first { $0.key == key }?.displayTitle ?? ""
        turnOffQuestion = NewPlanQuestion(reason: .turningOff(title), items: items)
        return true
    }

    func answerTurnOff(_ calendarID: String) {
        guard let key = turnOffKey else { return }
        cancelTurnOff()
        book.remove(key)
        commitSources()
        chooseNewPlans(calendarID)
    }

    func cancelTurnOff() {
        turnOffKey = nil
        turnOffQuestion = nil
    }

    /// A second calendar must not reopen the question for someone whose only
    /// calendar has been taking the plans all along.
    private func keepOnlyCalendar() {
        let sources = newPlanSources
        guard !sources.here.contains(where: { freshTicks.contains($0.calendarID) }),
              newPlans.keepOnlyOne(in: sources, device: Self.deviceName) else { return }
        keepNewPlans()
    }

    /// A plan was written while one calendar was all there was to choose
    /// from: plans go there, also once a second one is ticked.
    private func noteNewPlanWritten() {
        guard newPlans.keepOnlyOne(in: newPlanSources, device: Self.deviceName) else { return }
        keepNewPlans()
    }

    private func keepNewPlans() {
        if let data = try? JSONEncoder().encode(newPlans) { defaults.set(data, forKey: Keys.newPlans) }
        syncNewPlans()
    }

    /// Only once this device shares its setup: before that, the sources here
    /// and in iCloud may not be the same ones.
    private func syncNewPlans() {
        guard defaults.bool(forKey: Keys.setupJoined), !applyingSetup else { return }
        switch newPlans.sync(with: cloud.readNewPlans(), in: newPlanSources) {
        case .nothing: break
        case .publish: if let choice = newPlans.shared { cloud.writeNewPlans(choice) }
        case .take(let choice):
            guard choice != newPlans.shared else { return }
            newPlans.shared = choice
            if let data = try? JSONEncoder().encode(newPlans) { defaults.set(data, forKey: Keys.newPlans) }
        }
    }

    /// Saves the book, finds the sources again and restarts the sync.
    private func commitSources() {
        if bookReady {
            saveBook()
            sourceStates = book.states(calendars: localCalendars, targetID: targetID)
            if book.adopt(sourceStates, calendars: localCalendars, device: Self.deviceName) { saveBook() }
        }
        save()
        restartEngine()
        refreshQuestion()
        syncSetup()
    }

    private func saveBook() {
        if let data = try? JSONEncoder().encode(book) {
            defaults.set(data, forKey: Keys.book)
        }
    }

    var isConfigured: Bool {
        access == .granted && hasWorkCalendar && !activeSourceIDs.isEmpty
    }

    /// There is a day to show, also without a work calendar: hiding the
    /// person's own plans then would look as if they were gone.
    var showsDay: Bool {
        access == .granted && (hasWorkCalendar || !activeSourceIDs.isEmpty)
    }

    /// The card over the day. The one about an ended sign-in comes first.
    var dayGap: DayGap? {
        guard access == .granted, !isCutOff else { return nil }
        return DayGap.of(hasPersonal: !activeSourceIDs.isEmpty, hasWork: hasWorkCalendar)
    }

    /// The next card, once no calendar is missing.
    var setupStep: SetupStep? {
        guard access == .granted, !isCutOff, dayGap == nil else { return nil }
        return SetupStep.next(blocksWait: blocksWait, isCounted: !worksOnlyInGoogle || isGoogleCounted,
                              isBlocking: engine?.lastPassAt != nil && google.isWorkAccountSignedIn,
                              worksOnlyInGoogle: worksOnlyInGoogle, notifies: notifiesMeetings,
                              wasOffered: notificationsOffered)
    }

    /// Build 6V.1: the sync also runs with no personal calendar left, while
    /// the blocks of a removed one may still sit in the work calendar.
    var needsEngine: Bool {
        access == .granted && hasWorkCalendar && (!activeSourceIDs.isEmpty || !book.removedKeys.isEmpty)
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

    /// Build 6R (audit 2026-11-30): calendar changes come in bursts, and
    /// Holds' own writes add to them. The first change reloads at once, as
    /// before; changes in the next half second merge into one more reload at
    /// its end, so nothing is missed and a burst costs two reloads, not ten.
    private func storeChanged() {
        if storeReloadGate != nil {
            storeReloadPending = true
            return
        }
        reloadCalendars()
        reloadDay()
        reloadReminders()
        storeReloadGate = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self else { return }
            storeReloadGate = nil
            if storeReloadPending {
                storeReloadPending = false
                storeChanged()
            }
        }
    }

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
                MainActor.assumeIsolated { self?.storeChanged() }
            }
        }
        reloadCalendars()
        restartEngine()
        isStarted = true
        reloadDay()
        reloadReminders()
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
        updateSources()
        followWorkCalendar()
    }

    // MARK: Reminders (build 6D)

    /// Access to reminders was refused or limited: Settings says so.
    var remindersBlocked: Bool {
        let access = CalendarBridge.remindersAccess
        return access == .denied || access == .restricted || access == .writeOnly
    }

    /// The reminders due on one day, in time order.
    /// One still counting down to its move already stands at its new time (6L).
    func reminders(on day: Date) -> [ReminderItem] {
        guard showReminders else { return [] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        var list = reminderDays[start] ?? []
        guard let move = pendingMove, let moving = move.reminder, let newDue = move.newStart else { return list }
        list.removeAll { $0.id == moving.id }
        if calendar.isDate(newDue, inSameDayAs: start) {
            list.append(moving.moved(to: newDue))
            list.sort { ($0.due, $0.title) < ($1.due, $1.title) }
        }
        return list
    }

    /// The switch in Settings. Turning it on asks for access the first time;
    /// without access it stays off, as on iPhone.
    func setShowReminders(_ on: Bool) async {
        if on {
            var status = CalendarBridge.remindersAccess
            if status == .notDetermined {
                status = await bridge.requestRemindersAccess()
            }
            guard status == .full else {
                showReminders = false
                defaults.set(false, forKey: Keys.showReminders)
                return
            }
        }
        showReminders = on
        defaults.set(on, forKey: Keys.showReminders)
        reloadReminders()
    }

    /// Reads the reminders with a time from 45 days back to 400 ahead, the
    /// same stretch as on iPhone, so every day the window can show has them.
    func reloadReminders() {
        guard showReminders, CalendarBridge.remindersAccess == .full else {
            if !reminderDays.isEmpty { reminderDays = [:] }
            return
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let from = calendar.date(byAdding: .day, value: -45, to: today),
              let to = calendar.date(byAdding: .day, value: 400, to: today)
        else { return }
        Task { [weak self] in
            guard let self else { return }
            let found = await bridge.reminders(from: from, to: to)
            guard showReminders else { return }
            let days = Dictionary(grouping: found) { calendar.startOfDay(for: $0.due) }
            if days != reminderDays { reminderDays = days }
        }
    }

    /// A click on a reminder's circle (mockup S6dMacReminders): a check at
    /// once, written as done after 0.6 s. A second click before then takes
    /// the check back and nothing is written. The same as on iPhone.
    func tickReminder(_ reminder: ReminderItem) {
        if let pending = tickTasks.removeValue(forKey: reminder.id) {
            pending.cancel()
            tickedReminders.remove(reminder.id)
            return
        }
        tickedReminders.insert(reminder.id)
        tickTasks[reminder.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            tickTasks[reminder.id] = nil
            tickedReminders.remove(reminder.id)
            completeReminder(reminder)
        }
    }

    /// Completed in Reminders itself; the row goes at once.
    private func completeReminder(_ reminder: ReminderItem) {
        do {
            try bridge.completeReminder(id: reminder.id)
        } catch {
            moveMessage = "Couldn't mark “\(reminder.title)” as done: it changed a moment ago."
        }
        let day = Calendar.current.startOfDay(for: reminder.due)
        reminderDays[day]?.removeAll { $0.id == reminder.id }
        // Its card goes with it (build 6D.2).
        if reminderCard?.id == reminder.id { reminderCard = nil }
    }

    func openRemindersApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.reminders") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    /// Privacy & Security, Reminders.
    /// Build D4: "Not syncing" → System Settings, Apple Account.
    func openICloudSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    func openRemindersPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Notifications before work meetings

    /// The system's question shows the first time only. After a no the switch
    /// stays on, and Settings says what is missing.
    func setNotifiesMeetings(_ on: Bool) async {
        notifiesMeetings = on
        defaults.set(on, forKey: Keys.notifiesMeetings)
        closeNotificationsOffer()
        guard on else {
            updateMeetingAlerts()
            return
        }
        await notifier.ask()
        await refreshNotificationAccess()
        if google.alertMeetings == nil { engine?.syncNow() }
    }

    /// "Not Now" too: the switch in Settings stays the way to it.
    func closeNotificationsOffer() {
        guard !notificationsOffered else { return }
        notificationsOffered = true
        defaults.set(true, forKey: Keys.notificationsOffered)
    }

    /// Permission can change in the system's settings at any time.
    func refreshNotificationAccess() async {
        guard notifiesMeetings, worksOnlyInGoogle else { return }
        let refused = await notifier.access() == .refused
        if refused != notificationsRefused { notificationsRefused = refused }
        updateMeetingAlerts()
    }

    private func startNotifications() {
        notifier.onResult = { [weak self] result in
            self?.google.noteNotifications(scheduled: result.scheduled, added: result.added, removed: result.removed,
                                           failed: result.failed)
        }
        notifier.onOpen = { [weak self] eventID, start in self?.openMeeting(eventID: eventID, start: start) }
        google.onAlertMeetings = { [weak self] in
            if self?.isGoogleCounted == false { self?.isGoogleCounted = true }
            self?.updateMeetingAlerts()
            self?.openWaitingMeeting()
        }
    }

    /// Without a read of Google in this launch the ones already set stay:
    /// late news is better than a missed meeting.
    private func updateMeetingAlerts() {
        let isOtherAccount = google.signedInAddress != nil && !google.isWorkAccountSignedIn
        guard notifiesMeetings, worksOnlyInGoogle, !isOtherAccount else {
            notifier.clear()
            return
        }
        guard let meetings = google.alertMeetings else { return }
        let answers = answerOverrides.answers(for: google.meetings?.events ?? [])
        notifier.show(MeetingAlerts.plan(meetings, answers: answers) { ClockText.range($0, $1) })
    }

    /// Opens the meeting in the big window from the last read, or once the
    /// first read of this launch is in. Google is asked again either way.
    private func openMeeting(eventID: String, start: Date) {
        meetingToOpen = (eventID, start, Date().addingTimeInterval(60))
        if google.alertMeetings == nil {
            openWindow(on: start)
        } else {
            openWaitingMeeting()
        }
        engine?.syncNow()
    }

    private func openWaitingMeeting() {
        guard let waiting = meetingToOpen else { return }
        meetingToOpen = nil
        guard Date() < waiting.until else { return }
        let found = google.alertMeetings?.first { $0.eventID == waiting.eventID }
        let start = found?.start ?? waiting.start
        closeDetails(in: .window)
        // A cell of Month may have no line for it; the day always shows it.
        if windowSpan == .month { setWindowSpan(.day) }
        openWindow(on: start)
        guard let found, let item = windowItems[Calendar.current.startOfDay(for: start)]?.first(where: { $0.eventID == found.id })
        else {
            moveMessage = SettingsText.meetingGone
            return
        }
        moveMessage = nil
        meetingToShow = item
    }

    func meetingShown() {
        meetingToShow = nil
    }

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Day view

    var isShowingToday: Bool {
        Calendar.current.isDateInToday(selectedDay)
    }

    func showDay(_ date: Date) {
        closeDetails(in: .menuBar)
        selectedDay = Calendar.current.startOfDay(for: date)
        reloadDay()
    }

    func shiftDay(by days: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: days, to: selectedDay) {
            showDay(date)
        }
    }

    /// Build 10A.2: an answer Google has kept shows in the grid at once,
    /// before the calendar on this Mac catches up. `google` is Google's word
    /// for it ("accepted", "tentative", ...).
    func noteAnswer(_ google: String, on item: DayItem, others: String? = nil, onlyNotAnswered: Bool = false) {
        guard let answer = MyAnswer(google: google), let id = item.eventID else { return }
        // Build 10A.2b: the other dates still to come first, then this one,
        // which wins. "Accept the others" leaves dates already answered alone.
        if let others, let rest = MyAnswer(google: others) {
            answerOverrides.setSeries(rest, for: id, from: Date(), onlyNotAnswered: onlyNotAnswered)
        }
        answerOverrides.set(answer, for: id)
        updateMeetingAlerts()
        reloadDay()
    }

    /// Reads the selected day from the calendars. Cheap enough to run on every
    /// calendar change: it covers one day only.
    func reloadDay() {
        // The big window follows every change the menu bar sees.
        defer { reloadWindow() }
        if blocksWait { countPlansToBlock() }
        let fresh = google.meetings?.freshPlaces() ?? []
        if fresh != places { places = fresh }
        guard showsDay else {
            dayItems = []
            return
        }
        let start = selectedDay
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let sources = activeSourceIDs
        do {
            let snapshot = try bridge.snapshot(sourceIDs: sources, keys: sourceKeys, targetID: readTargetID, from: start, to: end)
            let settings = SyncSettings(
                blockTitle: blockTitle,
                visibleSourceIDs: Set(activeKeys),
                windowStart: start,
                windowEnd: end,
                skipAllDay: skipAllDay,
                skipFree: skipFree,
                skipDeclined: skipDeclined
            )
            let target = WorkMeetings.merge(device: snapshot.target, google: google.meetings, maxAge: meetingsMaxAge)
            answerOverrides.prune(target: target)
            dayItems = DayModel.items(
                sources: snapshot.sources, target: target, settings: settings, from: start, to: end,
                answers: answerOverrides.answers(for: target), extraBlocks: googleBlocks,
                hasWorkCalendar: hasWorkCalendar)
            dayError = nil
        } catch {
            dayItems = []
            dayError = "\(error)"
        }
    }

    // MARK: Big window

    /// The system calendar with the first weekday from Settings.
    var weekCalendar: Calendar {
        weekStart.calendar()
    }

    /// The month on screen in Month: the first of the anchor's month.
    var windowMonth: Date {
        weekCalendar.dateInterval(of: .month, for: windowAnchor)?.start ?? windowAnchor
    }

    /// The days on screen in the big window, each at midnight. Month: six
    /// weeks from the start of the week that holds the 1st, as on iPhone.
    var windowDays: [Date] {
        let calendar = weekCalendar
        let first: Date
        switch windowSpan {
        case .day, .threeDays:
            first = windowAnchor
        case .week:
            first = calendar.dateInterval(of: .weekOfYear, for: windowAnchor)?.start ?? windowAnchor
        case .month:
            return MonthDays.grid(of: windowAnchor, calendar: calendar)
        }
        return (0..<windowSpan.step).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    var windowShowsToday: Bool {
        if windowSpan == .month {
            return Calendar.current.isDate(Date(), equalTo: windowMonth, toGranularity: .month)
        }
        return windowDays.contains { Calendar.current.isDateInToday($0) }
    }

    func setWindowSpan(_ span: WindowSpan) {
        guard span != windowSpan else { return }
        closeDetails(in: .window)
        windowSpan = span
        defaults.set(span.rawValue, forKey: Keys.span)
        reloadWindow()
    }

    func shiftWindow(by steps: Int) {
        if windowSpan == .month {
            // As on iPhone: the next month with today picked, or its 1st.
            let calendar = Calendar.current
            guard let month = calendar.date(byAdding: .month, value: steps, to: windowMonth) else { return }
            let today = calendar.startOfDay(for: Date())
            showWindowDay(calendar.isDate(today, equalTo: month, toGranularity: .month) ? today : month)
            return
        }
        if let date = Calendar.current.date(byAdding: .day, value: steps * windowSpan.step, to: windowAnchor) {
            showWindowDay(date)
        }
    }

    func showWindowDay(_ date: Date, span: WindowSpan? = nil) {
        meetingToShow = nil
        closeDetails(in: .window)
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
        guard isWindowOpen, windowSpan == .day, showsDay else {
            monthMarks = []
            return
        }
        let calendar = Calendar.current
        guard let from = calendar.date(byAdding: .day, value: -7, to: panelMonth),
              let to = calendar.date(byAdding: .day, value: 45, to: panelMonth),
              let snapshot = try? bridge.snapshot(sourceIDs: activeSourceIDs, keys: sourceKeys, targetID: readTargetID, from: from, to: to)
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
        refreshOnOpen()
        // Already open: show the new day.
        reloadWindow()
    }

    /// Build 10A.2c (Anton 2026-12-01 20:43: new meetings reach the iPhone
    /// at once, the Mac only minutes later): opening the window or the menu
    /// asks the calendars to fetch from their servers, as opening Holds on
    /// iPhone does. The system decides when it really fetches; what arrives
    /// comes in through the store-changed notice. At most once a minute, so
    /// opening and closing often costs nothing (energy rule).
    private func refreshOnOpen() {
        let now = Date()
        guard now.timeIntervalSince(lastOpenRefresh) >= 60 else { return }
        lastOpenRefresh = now
        bridge.refresh()
        // With Google's meetings on screen a pass reads Google too: a new
        // meeting shows when the window opens, not at the next timer.
        if google.meetings != nil { engine?.syncNow() }
    }

    func windowDidOpen() {
        isWindowOpen = true
        refreshOnOpen()
        reloadWindow()
    }

    func windowDidClose() {
        isWindowOpen = false
        meetingToShow = nil
        cancelNewPlanAsk(in: .window)
        closeDetails(in: .window)
    }

    // MARK: Details

    /// Opens the details card for a plan or meeting, read fresh from the
    /// calendar. Nothing opens if the event can't be found any more.
    func showDetails(_ item: DayItem, in surface: DraftSurface) {
        reminderCard = nil
        if item.isGoogleOnly {
            showMeeting(item, in: surface)
            return
        }
        guard let ref = item.ref, let event = bridge.event(for: ref) else {
            details = nil
            return
        }
        detailsSurface = surface
        details = EventDetails(item: item, event: event)
    }

    /// A meeting only Google has yet: the card opens at once from the last
    /// read, then takes the place, call link and guests when Google answers,
    /// if the same meeting is still open.
    private func showMeeting(_ item: DayItem, in surface: DraftSurface) {
        guard let id = item.eventID, let summary = google.meetingSummary(id: id) else {
            details = nil
            return
        }
        detailsSurface = surface
        details = meetingCard(item, summary)
        Task { [weak self] in
            guard let full = await self?.google.meetingDetails(id: id),
                  let self, self.details?.item == item else { return }
            self.details = self.meetingCard(item, full)
        }
    }

    private func meetingCard(_ item: DayItem, _ meeting: MeetingInfo) -> EventDetails {
        EventDetails(item: item, meeting: meeting, calendarTitle: targetCalendar?.title ?? (worksOnlyInGoogle ? "Google" : ""),
                     accountTitle: targetCalendar?.account ?? google.signedInAddress ?? "")
    }

    /// Build 6D.2: a click on a reminder's row opens its card, as for a plan.
    func showReminderCard(_ reminder: ReminderItem, in surface: DraftSurface) {
        details = nil
        detailsSurface = surface
        reminderCard = reminder
    }

    /// Closes the card, a plan's or a reminder's; with a surface, only if it
    /// is open there.
    func closeDetails(in surface: DraftSurface? = nil) {
        guard details != nil || reminderCard != nil else { return }
        if let surface, surface != detailsSurface { return }
        details = nil
        reminderCard = nil
    }

    /// Reads all days on screen with one calendar query.
    func reloadWindow() {
        guard isWindowOpen else { return }
        let calendar = Calendar.current
        let days = windowDays
        guard showsDay,
              let first = days.first, let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last)
        else {
            windowItems = [:]
            return
        }
        let sources = activeSourceIDs
        do {
            let snapshot = try bridge.snapshot(sourceIDs: sources, keys: sourceKeys, targetID: readTargetID, from: first, to: end)
            let settings = SyncSettings(
                blockTitle: blockTitle,
                visibleSourceIDs: Set(activeKeys),
                windowStart: first,
                windowEnd: end,
                skipAllDay: skipAllDay,
                skipFree: skipFree,
                skipDeclined: skipDeclined
            )
            let target = WorkMeetings.merge(device: snapshot.target, google: google.meetings, maxAge: meetingsMaxAge)
            answerOverrides.prune(target: target)
            let answers = answerOverrides.answers(for: target)
            var result: [Date: [DayItem]] = [:]
            for day in days {
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                result[day] = DayModel.items(
                    sources: snapshot.sources, target: target, settings: settings, from: day, to: next,
                    answers: answers, extraBlocks: googleBlocks, hasWorkCalendar: hasWorkCalendar)
            }
            windowItems = result
            windowError = nil
            reloadMonthMarks()
        } catch {
            windowItems = [:]
            windowError = "\(error)"
        }
    }

    /// The working locations of one day, in the order its row shows them.
    func places(on day: Date) -> [WorkPlace] {
        places.isEmpty ? [] : WorkPlace.on(day, places)
    }

    // MARK: Quitting

    /// Asked by the app before it quits. Shows the question where the person
    /// can see it: the open window or the menu bar window.
    func askToQuit() {
        if isMenuOpen {
            quitPlace = .menu
        } else {
            if !isWindowOpen { openWindow() }
            quitPlace = .window
        }
    }

    func cancelQuit() {
        quitPlace = nil
    }

    /// The calendar a plan lives in, for the side panel.
    func calendarTitle(for item: DayItem) -> String? {
        guard let id = item.move?.calendarID, let info = calendars.first(where: { $0.id == id }) else { return nil }
        return info.account.isEmpty ? info.title : "\(info.title) · \(info.account)"
    }

    func confirmQuit() {
        quitConfirmed = true
        quitPlace = nil
        NSApp.terminate(nil)
    }


    // MARK: Moving plans

    /// The plan being moved or deleted, during the question and the countdown.
    var movePreview: (info: MoveInfo, newStart: Date?)? {
        if let question = seriesQuestion { return (question.info, question.edit?.start ?? question.newStart) }
        if let move = pendingMove, move.reminder == nil { return (move.info, move.newStart) }
        return nil
    }

    /// A reminder dragged to a new time (build 6L, as on iPhone): it stands
    /// there at once and is written after the 10-second undo ring.
    func requestReminderMove(_ reminder: ReminderItem, to newDue: Date) {
        guard abs(newDue.timeIntervalSince(reminder.due)) >= 60 else { return }
        closeDetails()
        moveMessage = nil
        let info = MoveInfo(eventID: reminder.id, calendarID: "", occurrenceStart: reminder.due,
                            occurrenceEnd: reminder.due, isRecurring: false)
        startCountdown(title: reminder.title, info: info, newStart: newDue, futureEvents: false, reminder: reminder)
    }

    /// How often a repeating plan repeats, read fresh for the question;
    /// nil when the calendar can't say it simply or the plan is gone.
    private func repeatPattern(_ info: MoveInfo) -> RepeatPattern? {
        let ref = EventRef(calendarID: info.calendarID, eventID: info.eventID, occurrenceStart: info.occurrenceStart)
        return bridge.event(for: ref).flatMap { RepeatPattern(event: $0) }
    }

    func requestMove(_ item: DayItem, to newStart: Date) {
        guard let info = item.move else { return }
        guard abs(newStart.timeIntervalSince(info.occurrenceStart)) >= 60 else { return }
        closeDetails()
        moveMessage = nil
        if info.isRecurring {
            seriesQuestion = SeriesQuestion(title: item.title, info: info, newStart: newStart,
                                            repeats: repeatPattern(info))
        } else {
            startCountdown(title: item.title, info: info, newStart: newStart, futureEvents: false)
        }
    }

    func requestDelete(_ item: DayItem) {
        guard let info = item.move else { return }
        closeDetails()
        moveMessage = nil
        if info.isRecurring {
            seriesQuestion = SeriesQuestion(title: item.title, info: info, newStart: nil,
                                            repeats: repeatPattern(info))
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
        if let reminder = move.reminder, let newDue = move.newStart {
            do {
                try bridge.moveReminder(id: reminder.id, to: newDue)
                let calendar = Calendar.current
                reminderDays[calendar.startOfDay(for: reminder.due)]?.removeAll { $0.id == reminder.id }
                reminderDays[calendar.startOfDay(for: newDue), default: []].append(reminder.moved(to: newDue))
                reminderDays[calendar.startOfDay(for: newDue)]?.sort { ($0.due, $0.title) < ($1.due, $1.title) }
                moveMessage = nil
            } catch {
                moveMessage = "Couldn't move “\(move.title)”: it changed a moment ago."
            }
            reloadReminders()
            return
        }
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
        let choices = creatableCalendars
        let picked: CalendarInfo?
        if let calendarID, let named = choices.first(where: { $0.id == calendarID }) {
            picked = named
        } else if asksForNewPlans {
            commitPendingMove()
            closeDetails()
            cancelDraft()
            moveMessage = nil
            newPlanAsk = NewPlanAsk(question: newPlanQuestion, start: start, surface: surface)
            return
        } else {
            picked = newPlanCalendar
        }
        guard let calendar = picked else {
            moveMessage = NewPlanText.noCalendar
            return
        }
        newPlanAsk = nil
        commitPendingMove()
        closeDetails()
        moveMessage = nil
        draftSurface = surface
        draftEditing = nil
        draftSerial += 1
        draft = DraftPlan(
            start: start, end: start.addingTimeInterval(3600),
            calendarID: calendar.id, calendarTitle: calendar.title)
    }

    /// The answer, then the plan that was waiting for it.
    func answerNewPlans(_ calendarID: String) {
        guard let ask = newPlanAsk else { return }
        newPlanAsk = nil
        chooseNewPlans(calendarID)
        startDraft(at: ask.start, in: ask.surface)
    }

    func cancelNewPlanAsk(in surface: DraftSurface) {
        if newPlanAsk?.surface == surface { newPlanAsk = nil }
    }

    /// Another calendar for the new plan in the card, for this plan only.
    func setDraftCalendar(_ id: String) {
        guard var changed = draft, changed.editing == nil,
              let calendar = creatableCalendars.first(where: { $0.id == id }) else { return }
        changed.calendarID = calendar.id
        changed.calendarTitle = calendar.title
        draft = changed
    }

    func cancelDraft() {
        draft = nil
        draftEditing = nil
    }

    /// Opens the editor on an existing personal plan.
    func startEdit(_ item: DayItem, in surface: DraftSurface) {
        guard let info = item.move else { return }
        commitPendingMove()
        closeDetails()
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
                seriesQuestion = SeriesQuestion(title: name, info: info, newStart: nil, edit: change,
                                                repeats: repeatPattern(info))
            } else {
                applyEdit(info, change, futureEvents: false)
            }
            return
        }
        do {
            try bridge.createEvent(title: name, start: draft.start, end: draft.end, calendarID: draft.calendarID)
            moveMessage = nil
            noteNewPlanWritten()
        } catch {
            moveMessage = "Couldn't add the plan: \(error)"
        }
        reloadDay()
    }

    private func startCountdown(title: String, info: MoveInfo, newStart: Date?, futureEvents: Bool,
                                reminder: ReminderItem? = nil) {
        // One move at a time: an earlier one still counting down is written now.
        commitPendingMove()
        let move = PendingMove(
            title: title, info: info, newStart: newStart, futureEvents: futureEvents,
            deadline: Date().addingTimeInterval(Self.undoSeconds), reminder: reminder)
        pendingMove = move
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoSeconds * 1_000_000_000))
            guard let self, self.pendingMove?.id == move.id else { return }
            self.commitPendingMove()
        }
    }

    /// Opens Calendar on the event when it can, otherwise just opens Calendar.
    func openInCalendar(_ item: DayItem) {
        // Work meetings carry "id|start"; Calendar wants the id alone. A plan
        // Holds can't move has no `eventID`, but its `ref` knows the event.
        if let id = (item.eventID ?? item.ref?.eventID)?.split(separator: "|").first.map(String.init),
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
        workCalendarNote = nil
        chooseTarget(id, waits: false)
    }

    private func chooseTarget(_ id: String?, waits: Bool) {
        if let id, let key = sourceKeys[id] { book.remove(key) }
        // Build 6G: choosing a work calendar on a Mac with no setup yet sets
        // it up by hand, as "Start fresh" does.
        if id != nil, targetID == nil, book.entries.isEmpty, !defaults.bool(forKey: Keys.setupJoined) {
            startFresh()
        }
        targetID = id
        // A calendar on this Mac takes over from the account; "Choose…"
        // leaves neither.
        google.stopUsingAsWorkCalendar()
        setBlocksWait(waits)
        pickTarget(id.flatMap { id in calendars.first { $0.id == id }?.title })
        commitSources()
    }

    /// Ticking takes over a source from the iPhone with the same name;
    /// unticking removes the source everywhere and clears its blocks.
    func setSource(_ id: String, on: Bool) {
        if on {
            if let calendar = calendars.first(where: { $0.id == id }) {
                keepOnlyCalendar()
                freshTicks.insert(id)
                book.add(LocalCalendar(id: calendar.id, title: calendar.title), states: sourceStates,
                         device: Self.deviceName)
            }
        } else if let key = sourceKeys[id] {
            if asksBeforeTurningOff(key) { return }
            book.remove(key)
        }
        commitSources()
    }

    func setBlockTitle(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != blockTitle else { return }
        blockTitle = trimmed
        save()
        restartEngine()
        syncSetup()
    }

    /// A rule turned off puts new blocks into the work calendar right away,
    /// a rule turned on takes them out, here and on the other devices.
    func setSkip(allDay: Bool? = nil, free: Bool? = nil, declined: Bool? = nil) {
        if let allDay { skipAllDay = allDay }
        if let free { skipFree = free }
        if let declined { skipDeclined = declined }
        defaults.set(skipAllDay, forKey: Keys.skipAllDay)
        defaults.set(skipFree, forKey: Keys.skipFree)
        defaults.set(skipDeclined, forKey: Keys.skipDeclined)
        restartEngine()
        syncSetup()
    }

    func setTimer(_ minutes: Int) {
        guard Self.timerChoices.contains(minutes), minutes != timerMinutes else { return }
        timerMinutes = minutes
        save()
        restartEngine()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        defaults.set(paused, forKey: Keys.paused)
        engine?.setPaused(paused)
    }

    /// "Sync now" and the status icon.
    func syncNow() {
        noteOffline()
        engine?.syncNow()
    }

    /// How many blocks the first pass would add; for the question before it.
    private(set) var plansToBlock = 0

    private func countPlansToBlock() {
        guard access == .granted, hasWorkCalendar else {
            plansToBlock = 0
            return
        }
        let now = Date()
        let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
        guard let snapshot = try? bridge.snapshot(sourceIDs: activeSourceIDs, keys: sourceKeys, targetID: readTargetID,
                                                  from: now, to: end) else { return }
        let target = worksOnlyInGoogle
            ? WorkMeetings.merge(device: [], google: google.meetings, maxAge: meetingsMaxAge) : snapshot.target
        let settings = SyncSettings(blockTitle: blockTitle, visibleSourceIDs: Set(activeKeys), windowStart: now,
                                    windowEnd: end, skipAllDay: skipAllDay, skipFree: skipFree, skipDeclined: skipDeclined)
        let count = SyncPlanner.plan(sources: snapshot.sources, target: target, settings: settings).create.count
        if count != plansToBlock { plansToBlock = count }
    }

    // MARK: Remove all blocks

    /// How many blocks the question names; nil while it is not on screen.
    private(set) var removeCount: Int?
    private(set) var removeMessage: String?
    /// Counting or removing at Google takes a moment.
    private(set) var isRemoving = false

    /// Past blocks go too, so nothing of Holds is left behind. The same
    /// stretch as on iPhone.
    private var removeRange: (from: Date, to: Date) {
        (Date().addingTimeInterval(-30 * 86_400), Date().addingTimeInterval(400 * 86_400))
    }

    /// Counts the blocks first, for the question.
    func prepareRemoveAll() {
        guard hasWorkCalendar, !isRemoving else { return }
        removeMessage = nil
        let range = removeRange
        if let target = readTargetID {
            do {
                removeCount = try bridge.countBlocks(targetID: target, from: range.from, to: range.to)
            } catch {
                removeMessage = "Couldn't count the blocks: \(error)"
            }
            return
        }
        isRemoving = true
        Task { [weak self] in
            guard let self else { return }
            let count = await google.countOwnBlocks(from: range.from, to: range.to)
            isRemoving = false
            if let count {
                removeCount = count
            } else {
                removeMessage = "Couldn't reach Google to count the blocks. Try again."
            }
        }
    }

    func cancelRemoveAll() {
        removeCount = nil
    }

    /// Pauses first: a running engine would put the blocks straight back.
    func removeAll() {
        removeCount = nil
        guard hasWorkCalendar, !isRemoving else { return }
        isRemoving = true
        setPaused(true)
        let range = removeRange
        Task { [weak self] in
            // A pass already writing would add blocks behind the removal.
            while self?.engine?.isPassing == true {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let self else { return }
            defer { isRemoving = false }
            let kept = "Holds is paused, so it won't add them back until you resume."
            func removed(_ count: Int) -> String { "Removed \(count) block\(count == 1 ? "" : "s")." }
            if let target = readTargetID {
                do {
                    let count = try bridge.removeAllBlocks(targetID: target, from: range.from, to: range.to)
                    removeMessage = removed(count) + " " + kept
                } catch {
                    removeMessage = "Couldn't remove blocks: \(error)"
                }
                reloadDay()
                return
            }
            let done = await google.removeOwnBlocks(from: range.from, to: range.to)
            if done.isComplete {
                removeMessage = removed(done.removed) + " " + kept
            } else if let left = done.left {
                removeMessage = removed(done.removed) + " \(left) \(left == 1 ? "is" : "are") still there. Try again."
            } else {
                removeMessage = "Couldn't reach Google. No blocks were removed."
            }
        }
    }

    func setKeepInDock(_ on: Bool) {
        keepInDock = on
        defaults.set(on, forKey: Keys.keepInDock)
        applyDockPolicy()
    }

    func setShowWeekNumbers(_ on: Bool) {
        showWeekNumbers = on
        defaults.set(on, forKey: WeekPrefs.numbersKey)
        syncSetup()
    }

    /// Changes Month, Week and the small month at once.
    func setWeekStart(_ start: WeekStart) {
        guard start != weekStart else { return }
        weekStart = start
        defaults.set(start.rawValue, forKey: WeekPrefs.startKey)
        reloadWindow()
        syncSetup()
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

    /// Build D1 (mockup S6gMacQuit): the engine's last 100 steps for the
    /// clipboard, with how this run started on top, so a problem can be
    /// pasted into a message. The log lives in memory and is gone after
    /// Quit. Temporary, for testing: removed before the App Store, with the
    /// Background test card on iPhone.
    func copySyncLog() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var lines = ["Holds \(version) (\(build)) on Mac · \(launchNote)"]
        for entry in engine?.log ?? [] {
            let stamp = entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute().second())
            lines.append("\(stamp) · \(entry.text)")
        }
        if engine?.log.isEmpty ?? true { lines.append("No sync steps yet.") }
        // Build 10A.1: the Google steps, then the whole text once more
        // through LogSafe, so no token, code or header reaches the clipboard.
        for entry in google.log {
            let stamp = entry.date.formatted(.dateTime.day().month(.abbreviated).hour().minute().second())
            lines.append("\(stamp) · \(entry.text)")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(LogSafe.scrub(lines.joined(separator: "\n")), forType: .string)
    }

    /// Build 10A.1: checks the Google sign-in now and then every hour. The
    /// account itself refreshes at most every six hours, and only when
    /// signed in, so most ticks do nothing and send nothing.
    func startGoogleChecks() {
        guard google.isAvailable, googleTimer == nil else { return }
        Task { await google.checkIfDue() }
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.google.checkIfDue() }
        }
        timer.tolerance = 600
        RunLoop.main.add(timer, forMode: .common)
        googleTimer = timer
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
        // The old list stays written, so an older build still finds the
        // calendars. Not before the book is ready: it would empty the list.
        if bookReady { defaults.set(Array(sourceIDs), forKey: Keys.sources) }
        defaults.set(targetID, forKey: Keys.target)
        defaults.set(blockTitle, forKey: Keys.title)
        defaults.set(timerMinutes, forKey: Keys.timer)
    }

    // MARK: Shared setup (build 6G)

    /// A work calendar or sources: this Mac has a setup of its own.
    private var isSetUp: Bool {
        targetID != nil || !book.entries.isEmpty
    }

    /// The calendars are read, so the setup here is complete.
    private var setupReady: Bool {
        bookReady && access == .granted && !calendars.isEmpty
    }

    private var currentSetup: SharedSetup {
        SharedSetup(sources: book.entries, removedKeys: book.removedKeys, targetTitle: sharedTarget,
                    targetAccount: targetCalendar?.account, blockTitle: blockTitle,
                    skipAllDay: skipAllDay, skipFree: skipFree, skipDeclined: skipDeclined,
                    weekStart: weekStart.rawValue, showWeekNumbers: showWeekNumbers, device: Self.deviceName)
    }

    /// After every change here and every change in iCloud: sends, takes or
    /// offers the setup, by the rules in `SetupSync`.
    private func syncSetup(_ known: SharedSetup? = nil) {
        // A calendar Holds picked itself is not passed on before the yes:
        // another device would start writing there.
        guard !applyingSetup, !blocksWait else { return }
        let local = SetupSync.Local(
            joined: defaults.bool(forKey: Keys.setupJoined),
            isSetUp: isSetUp,
            startedFresh: defaults.bool(forKey: Keys.setupFresh),
            lastStamp: defaults.object(forKey: Keys.setupStamp) as? Date,
            device: Self.deviceName
        )
        let action = SetupSync.decide(remote: known ?? cloud.read(), current: currentSetup, local: local)
        if case .offer(let setup) = action {
            if !(isSetUp && offerPostponed) { setupOffer = setup }
            return
        }
        // Sending or taking needs the calendars: run again once they are read.
        guard setupReady else { return }
        switch action {
        case .nothing, .offer: break
        case .publish: publishSetup()
        case .join(let stamp): noteSynced(stamp)
        case .apply(let setup): applySetup(setup)
        }
    }

    private func publishSetup() {
        var setup = currentSetup
        setup.savedAt = Date()
        cloud.write(setup)
        setupOffer = nil
        noteSynced(setup.savedAt)
    }

    private func noteSynced(_ stamp: Date) {
        defaults.set(true, forKey: Keys.setupJoined)
        defaults.set(stamp, forKey: Keys.setupStamp)
        let now = Date()
        defaults.set(now, forKey: Keys.setupSynced)
        settingsSyncedAt = now
        refreshCloudState()
        syncNewPlans()
    }

    /// Build D4 (mockup S6hCloudStatus): signed in to iCloud here, and when
    /// and where the shared setup last changed, for the status in Settings.
    private(set) var cloudAvailable = true
    private(set) var cloudLastChange: Date?
    private(set) var cloudLastDevice: String?

    private func refreshCloudState() {
        cloudAvailable = cloud.isAvailable
        let saved = cloud.read()
        cloudLastChange = saved?.savedAt
        cloudLastDevice = saved?.device
    }

    /// A work calendar chosen in Settings: the shared one changes, unless the
    /// shared one is not on this Mac and the choice only says which it is here.
    private func pickTarget(_ title: String?) {
        guard let title else {
            setSharedTarget(nil)
            defaults.set(false, forKey: Keys.targetPicked)
            return
        }
        let result = SharedSetup.picking(title, shared: sharedTarget, calendars: localCalendars)
        setSharedTarget(result.shared)
        defaults.set(result.picked, forKey: Keys.targetPicked)
        defaults.set(title, forKey: Keys.targetSeen)
    }

    private func setSharedTarget(_ title: String?) {
        sharedTarget = title
        defaults.set(title, forKey: Keys.sharedTarget)
    }

    /// Takes the setup from iCloud. The links to calendars on this Mac stay;
    /// a work calendar not found here by name is left for the person to pick.
    private func applySetup(_ remote: SharedSetup) {
        guard setupReady else {
            pendingSetup = remote
            return
        }
        let setup = remote.keepingRemovals(book.removedKeys)
        applyingSetup = true
        book.take(setup)
        setSharedTarget(setup.targetTitle)
        // The account chosen here stays: another device's calendar name must
        // not move this one's blocks.
        let staysInGoogle = targetID == nil && google.hasWorkAccount
        targetID = staysInGoogle ? nil : SharedSetup.targetID(for: setup.targetTitle, calendars: targetCandidates(for: setup.targetTitle),
                                        current: targetID, currentIsPicked: defaults.bool(forKey: Keys.targetPicked))
        let picked = targetCalendar.map { SharedSetup.picking($0.title, shared: setup.targetTitle, calendars: localCalendars).picked }
        defaults.set(picked ?? false, forKey: Keys.targetPicked)
        defaults.set(targetCalendar?.title, forKey: Keys.targetSeen)
        blockTitle = setup.blockTitle
        skipAllDay = setup.skipAllDay
        skipFree = setup.skipFree
        skipDeclined = setup.skipDeclined
        defaults.set(skipAllDay, forKey: Keys.skipAllDay)
        defaults.set(skipFree, forKey: Keys.skipFree)
        defaults.set(skipDeclined, forKey: Keys.skipDeclined)
        weekStart = WeekStart(rawValue: setup.weekStart) ?? .system
        showWeekNumbers = setup.showWeekNumbers
        defaults.set(weekStart.rawValue, forKey: WeekPrefs.startKey)
        defaults.set(showWeekNumbers, forKey: WeekPrefs.numbersKey)
        setupOffer = nil
        commitSources()
        applyingSetup = false
        noteSynced(remote.savedAt)
        reloadWindow()
        // A source removed here at the same time stays removed: send that back.
        if !setup.sameSettings(as: remote) { publishSetup() }
    }

    /// "Use iPhone setup".
    func useSetupOffer() {
        guard let offer = setupOffer else { return }
        setupOffer = nil
        applySetup(offer)
    }

    /// The offer on a Mac that has a setup of its own: a sheet over the window.
    var offersOverOwnSetup: Bool {
        setupOffer != nil && isSetUp
    }

    /// "Not now".
    func postponeSetupOffer() {
        offerPostponed = true
        setupOffer = nil
    }

    /// "Start fresh": this Mac is set up by hand, and that setup is then shared.
    func startFresh() {
        setupOffer = nil
        defaults.set(true, forKey: Keys.setupFresh)
    }

    // MARK: Engine

    // MARK: The work calendar of the signed-in account

    /// Reading Google to find the account's calendar here.
    private(set) var isFindingWorkCalendar = false
    /// What came of it, in words for the person.
    private(set) var workCalendarNote: String?
    /// The device's copy of the account's main calendar, once found.
    private(set) var foundOnDeviceID: String?
    /// The calendar's id, or the account's stand-in, that Holds picked itself
    /// and the person has not said yes to yet.
    private var blocksWaitFor: String?

    /// Nothing is written until the person has seen which calendar Holds
    /// picked. Only for that one: a calendar chosen earlier that comes back
    /// owes no second yes.
    var blocksWait: Bool {
        guard let blocksWaitFor else { return false }
        return blocksWaitFor == (worksOnlyInGoogle ? Self.googleTargetID : targetCalendar?.id)
    }

    /// The work calendar in a sentence.
    var workTitle: String {
        targetCalendar?.title ?? (worksOnlyInGoogle ? WorkAccountText.google : "your work calendar")
    }

    /// The account stands next to the calendars as a choice of its own,
    /// except when its calendar is the one already chosen here.
    var showsAccountChoice: Bool {
        if worksOnlyInGoogle { return true }
        guard google.signedInAddress != nil else { return false }
        guard let here = targetCalendar else { return true }
        return here.id != foundOnDeviceID && google.blockPath != .google
    }

    /// Blocks go into another calendar of the signed-in account than its main
    /// one. Said only when Holds knows the main one is here too: a work
    /// calendar of some other account is no mistake.
    var targetWarning: String? {
        guard google.signedInAddress != nil, let here = targetCalendar, let main = foundOnDeviceID, here.id != main,
              calendars.first(where: { $0.id == main })?.account == here.account else { return nil }
        return WorkAccountText.otherCalendar(here.title)
    }

    /// The account was the only way to the work calendar, and it is gone.
    var isCutOff: Bool {
        guard worksOnlyInGoogle else { return false }
        switch google.status {
        case .expired, .signedOut, .signingIn: return true
        case .signedIn, .unavailable: return false
        }
    }

    /// Signing in never changes a calendar already chosen.
    func signInFinished() async {
        guard google.signedInAddress != nil else { return }
        signOutNote = nil
        updateMeetingAlerts()
        if targetCalendar == nil, !google.hasWorkAccount {
            await findWorkCalendar(byHand: false)
        } else {
            engine?.syncNow()
            // Only to know when blocks go to another calendar of this account.
            let search = await searchMainCalendar()
            if case .onDevice(let id) = search, google.signedInAddress != nil { setFound(id) }
        }
    }

    /// One read of Google. Only calendars Holds could write to are compared.
    private func searchMainCalendar() async -> WorkCalendarSearch {
        let now = Date()
        let start = now.addingTimeInterval(-30 * 86_400)
        let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
        let copies = calendars.filter(\.isWritable).map { calendar in
            DeviceCalendar(id: calendar.id, title: calendar.title,
                           externalIDs: (try? bridge.snapshot(sourceIDs: [], targetID: calendar.id, from: start, to: end))?
                               .targetExternalIDs ?? [])
        }
        return await google.findWorkCalendar(among: copies, from: start, to: end)
    }

    private func setFound(_ id: String?) {
        foundOnDeviceID = id
        defaults.set(id, forKey: Keys.mainCalendar)
    }

    /// The account's own calendar becomes the work calendar: the copy on this
    /// device when there is one, otherwise the account itself. `byHand`: a tap
    /// on the account, which may replace another choice.
    func findWorkCalendar(byHand: Bool) async {
        guard !isFindingWorkCalendar, access == .granted, let address = google.signedInAddress else { return }
        isFindingWorkCalendar = true
        workCalendarNote = nil
        defer { isFindingWorkCalendar = false }
        let search = await searchMainCalendar()
        // Signed out, or a calendar picked by hand, while Google answered.
        guard google.signedInAddress == address, byHand || targetCalendar == nil else { return }
        var here: String?
        switch search {
        case .noAnswer:
            workCalendarNote = WorkAccountText.noAnswer
            return
        case .onDevice(let id): here = id
        case .onlyInGoogle: break
        }
        setFound(here)
        if let here, sourceIDs.contains(here), let title = calendars.first(where: { $0.id == here })?.title {
            // Probably a private account: its plans must not turn into work.
            workCalendarNote = WorkAccountText.isPersonal(title)
            return
        }
        if let here, calendars.contains(where: { $0.id == here && $0.isWritable }) {
            chooseTarget(here, waits: !byHand)
            workCalendarNote = WorkAccountText.picked(address)
        } else {
            // Choosing on a Mac with no setup yet sets it up by hand.
            if targetID == nil, book.entries.isEmpty, !defaults.bool(forKey: Keys.setupJoined) { startFresh() }
            guard google.useAsWorkCalendar() else {
                workCalendarNote = WorkAccountText.noAnswer
                return
            }
            // Not by hand: a calendar that is only gone for now is kept, and
            // takes over again when it is back.
            if byHand { targetID = nil }
            setBlocksWait(!byHand)
            commitSources()
        }
    }

    /// "Add N Blocks" after Holds picked the calendar.
    func allowBlocks() {
        setBlocksWait(false)
        restartEngine()
        syncSetup()
    }

    private func setBlocksWait(_ waits: Bool) {
        if waits { isGoogleCounted = false }
        blocksWaitFor = waits ? (worksOnlyInGoogle ? Self.googleTargetID : targetCalendar?.id) : nil
        defaults.set(blocksWaitFor, forKey: Keys.blocksWait)
        if blocksWait { countPlansToBlock() }
    }

    // MARK: Sign out

    /// Asked only when this device loses its last way to the work calendar.
    var asksToSignOut = false
    private(set) var signOutNote: String?

    func requestSignOut() {
        signOutNote = nil
        if worksOnlyInGoogle, google.isWorkAccountSignedIn, !blocksWait {
            asksToSignOut = true
        } else {
            signOut()
        }
    }

    /// Also "Sign Out, Keep Blocks".
    func signOut() {
        let wasOnly = worksOnlyInGoogle
        google.signOut()
        guard google.signedInAddress == nil else { return }
        notifier.clear()
        workCalendarNote = nil
        setFound(nil)
        google.stopUsingAsWorkCalendar()
        guard wasOnly else { return }
        setBlocksWait(false)
        commitSources()
    }

    /// Nobody is signed out while blocks stay behind without a word.
    func removeBlocksAndSignOut() {
        guard !isRemoving else { return }
        isRemoving = true
        let wasPaused = isPaused
        setPaused(true)
        let range = removeRange
        Task { [weak self] in
            // A pass already writing would add blocks behind the removal.
            while self?.engine?.isPassing == true {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard let self else { return }
            defer { isRemoving = false }
            let done = await google.removeOwnBlocks(from: range.from, to: range.to)
            guard done.isComplete else {
                // Running on would put the removed ones straight back.
                if done.removed == 0 { setPaused(wasPaused) }
                signOutNote = WorkAccountText.stillSignedIn(removed: done.removed, left: done.left)
                return
            }
            signOut()
            if google.signedInAddress == nil { setPaused(wasPaused) }
        }
    }

    // MARK: Offline

    /// "You’re offline…" after Sync now, for a few seconds.
    private(set) var showsOfflineNote = false
    @ObservationIgnored private var offlineNoteTask: Task<Void, Never>?

    private func startConnection() {
        connection.onReturn = { [weak self] in
            self?.hideOfflineNote()
            self?.engine?.syncNow()
        }
        connection.start()
    }

    private func noteOffline() {
        guard connection.isOffline else { return }
        showsOfflineNote = true
        offlineNoteTask?.cancel()
        offlineNoteTask = Task { [weak self] in
            try? await Task.sleep(for: OfflineText.shownFor)
            guard !Task.isCancelled else { return }
            self?.hideOfflineNote()
        }
    }

    private func hideOfflineNote() {
        offlineNoteTask?.cancel()
        offlineNoteTask = nil
        if showsOfflineNote { showsOfflineNote = false }
    }

    // MARK: The work calendar comes back

    /// Keeps what the chosen work calendar looks like, and takes it again
    /// when the system brings it back under a new id.
    private func findReturnedTarget() {
        if let here = targetCalendar {
            let mark = WorkCalendarMark(id: here.id, title: here.title, account: here.account)
            guard mark != targetMark else { return }
            targetMark = mark
            defaults.set(try? JSONEncoder().encode(mark), forKey: Keys.targetMark)
            return
        }
        let candidates = calendars.map {
            WorkCalendarMark.Candidate(id: $0.id, title: $0.title, account: $0.account, isWritable: $0.isWritable)
        }
        guard let back = targetMark?.returned(chosenID: targetID, calendars: candidates, personal: sourceIDs) else { return }
        // The yes still owed goes with the calendar to its new id.
        if blocksWaitFor != nil, blocksWaitFor == targetID {
            blocksWaitFor = back
            defaults.set(back, forKey: Keys.blocksWait)
        }
        targetID = back
        defaults.set(back, forKey: Keys.target)
        DeviceReturn.markReturned(targetID: back, defaults: defaults)
        targetCameBack = true
        findReturnedTarget()
    }

    /// Which way the running engine was built for.
    @ObservationIgnored private var engineOnlyInGoogle = false

    /// The work calendar came to this Mac or left it: the engine must not go
    /// on with the other way.
    private func followWorkCalendar() {
        let isBack = DeviceReturn.cameBack(chosenID: targetID, isHere: targetCalendar != nil,
                                           anyCalendars: !calendars.isEmpty, defaults: defaults)
        // Stopped for want of a calendar: the Mac runs for weeks, so waiting
        // for the next launch would leave the person unblocked all that time.
        let canStart = isStarted && engine == nil && needsEngine
        if targetCameBack || isBack || canStart || (engine != nil && engineOnlyInGoogle != worksOnlyInGoogle) {
            restartEngine()
        }
        targetCameBack = false
    }

    /// The first engine was built, or tried: before that the launch does it.
    @ObservationIgnored private var isStarted = false

    private func restartEngine() {
        stopEngine()
        engineOnlyInGoogle = worksOnlyInGoogle
        updateMeetingAlerts()
        DeviceReturn.note(onlyThroughAccount: worksOnlyInGoogle, targetID: readTargetID, defaults: defaults)
        guard needsEngine, let engineTarget = readTargetID ?? (worksOnlyInGoogle ? Self.googleTargetID : nil)
        else {
            // No engine, and still a new choice of calendars to draw.
            reloadDay()
            return
        }

        let config = EngineConfig(
            sourceIDs: activeSourceIDs,
            sourceKeys: sourceKeys,
            removedSourceIDs: book.removedKeys,
            visibleSourceIDs: Array(book.visibleSourceIDs(sourceStates, calendars: localCalendars, targetID: targetID)),
            targetID: engineTarget,
            blockTitle: blockTitle,
            days: Self.daysAhead,
            timerMinutes: timerMinutes,
            skipAllDay: skipAllDay,
            skipFree: skipFree,
            skipDeclined: skipDeclined,
            // While blocks wait for a yes, an account alone still shows its meetings.
            writes: writesBlocks && (worksOnlyInGoogle || !blocksWait),
            remoteWrites: !blocksWait
                && (worksOnlyInGoogle ? GoogleBlockWrites.enabledWithoutDevice : GoogleBlockWrites.enabled),
            onlyRemote: worksOnlyInGoogle
        )
        let newEngine = SyncEngine(bridge: bridge, config: config)
        // The work calendar goes through the Google sign-in when it shows the
        // same calendar as this device; otherwise through the device, as before.
        googleBlocks = []
        if google.isAvailable { newEngine.remote = google }
        newEngine.onRemoteBlocks = { [weak self] blocks in
            self?.googleBlocks = blocks
            self?.reloadDay()
        }
        google.onMeetings = { [weak self] in self?.reloadDay() }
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
