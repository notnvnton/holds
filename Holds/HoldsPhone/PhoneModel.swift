import CalendarBridge
import EventKit
import Foundation
import GoogleCalendar
import HoldsUI
import Observation
import SyncCore
import UIKit

struct PhoneCalendar: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
    let isWritable: Bool
}

/// A personal plan and the time its block will take, for the preview step.
struct PreviewPair: Identifiable {
    let id = UUID()
    let title: String
    let interval: Interval
}

/// In order: Back goes to the step before (build 6L adds `reminders`).
enum OnboardingStep: Int {
    case promise, work, personal, reminders, preview, done

    /// Where Back and the swipe from the left edge go; none on the first
    /// step and on Done, when the blocks are already added.
    var previous: OnboardingStep? {
        switch self {
        case .work: .promise
        case .personal: .work
        case .reminders: .personal
        case .preview: .reminders
        case .promise, .done: nil
        }
    }
}

/// What Holds' own editor changes on an existing plan (build E).
struct PlanEdit: Equatable {
    let title: String
    let start: Date
    let end: Date
    /// Another calendar for a single plan; nil keeps the calendar.
    let calendarID: String?
    /// The title is new, so the undo pill says "will be updated".
    let isRenamed: Bool
}

/// A move, a deletion or an edit waiting out the undo countdown. Nothing is
/// written to the calendar until the countdown ends, as on the Mac.
struct PhonePendingChange: Equatable {
    let id = UUID()
    let title: String
    let info: MoveInfo
    /// nil means the plan is being deleted. For an edit, the new start.
    let newStart: Date?
    let futureEvents: Bool
    let deadline: Date
    /// Set when the change comes from the editor.
    var edit: PlanEdit? = nil
    /// Set when a reminder is moving (build 6L); `info` then only carries
    /// its old time, for the pill's wording.
    var reminder: ReminderItem? = nil
}

/// A repeating plan is being moved, edited or deleted: ask how far it goes.
struct PhoneSeriesQuestion: Equatable {
    let title: String
    let info: MoveInfo
    /// nil means the plan is being deleted. For an edit, the new start.
    let newStart: Date?
    var edit: PlanEdit? = nil
    /// How often it repeats, in words (mockup S10hRepeatTitle).
    var repeats: RepeatPattern? = nil

    var isDeleting: Bool { newStart == nil && edit == nil }
}

/// The iPhone's own model, written apart from the Mac's AppModel and
/// following the same logic: the choices live in UserDefaults, and any
/// change rebuilds one SyncEngine from them.
@Observable
@MainActor
final class PhoneModel {
    /// One model for the app and the Shortcuts action (stage 5): the action
    /// may start Holds without a screen, and then it is the first to ask.
    static let shared = PhoneModel()


    /// Until stage 7 Holds writes only to a calendar with this name. Build 6G:
    /// the same test calendar as on the Mac, now that both share one setup
    /// and find calendars by name ("Holds Test iPhone" before).
    /// Any other target runs as a dry run.
    static let testCalendarTitle = "Holds Test"
    static let daysAhead = SyncWindow.daysAhead
    static let titleChoices = ["Busy 🔒", "Busy", "Занят", "Personal"]

    private(set) var access: CalendarAccess = CalendarBridge.access
    /// The Google account on this iPhone: answers invitations, and takes the
    /// blocks when it shows the same work calendar as this iPhone.
    let google: GoogleAccount
    /// Blocks Google has after the last pass through it: a plan shows as
    /// blocked before this iPhone's calendar fetches them.
    @ObservationIgnored private var googleBlocks: Set<Interval> = []
    private(set) var calendars: [PhoneCalendar] = []
    private(set) var targetID: String?
    /// Build 6V: the personal calendars as sources with their own keys, and
    /// how each one is found on this iPhone.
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
    private(set) var blockTitle: String
    private(set) var skipAllDay: Bool
    private(set) var skipFree: Bool
    private(set) var skipDeclined: Bool
    private(set) var isOnboarded: Bool
    private(set) var isPaused: Bool
    /// Reminders with a time in My day and the widget (build 5E). Off until
    /// the person turns it on in Settings, which asks for access then.
    private(set) var showReminders: Bool
    /// Holds notifies before work meetings. Off until the person turns it on,
    /// which asks for permission then; kept on this iPhone only, as permission is.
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
    /// Build M: week numbers in Month and the first day of the week, kept
    /// under the same keys as on the Mac (`WeekPrefs`), for stage 6.
    private(set) var showWeekNumbers: Bool
    private(set) var weekStart: WeekStart
    /// "Use your Mac setup?": the setup in iCloud, while this iPhone has none.
    private(set) var setupOffer: SharedSetup?
    /// When this iPhone last sent or took the shared setup: "Settings synced 11:42".
    private(set) var settingsSyncedAt: Date?
    @ObservationIgnored private let cloud = SetupCloud()
    /// The work calendar by name, as shared. Kept when it is not on this iPhone.
    @ObservationIgnored private var sharedTarget: String?
    @ObservationIgnored private var targetMark: WorkCalendarMark?
    @ObservationIgnored private var targetCameBack = false
    /// Is there a network at all.
    let connection = Connection()
    /// "Use Mac setup" before the calendars could be read.
    @ObservationIgnored private var pendingSetup: SharedSetup?
    /// True while a setup from iCloud is put in place: nothing is sent back then.
    @ObservationIgnored private var applyingSetup = false
    /// "Not now" on an iPhone with its own setup: asked again at the next start.
    @ObservationIgnored private var offerPostponed = false
    /// A tapped reminder's sheet.
    var reminderSheet: ReminderItem?
    private(set) var engine: SyncEngine?
    /// A one-line outcome to show, such as the result of Remove all blocks.
    private(set) var message: String?

    var step: OnboardingStep = .promise
    /// The last move went back, so screens slide in from the left (6L).
    private(set) var stepBack = false
    /// The block name while it is being typed; saved by `commitTitle`.
    var titleDraft: String
    /// Upcoming plans that get a block, the first few shown as pairs.
    private(set) var previewPairs: [PreviewPair] = []
    /// All upcoming plans that get a block, with or without one already.
    private(set) var previewCount = 0
    /// Blocks that adding will create; the rest are in place already.
    private(set) var previewNewCount = 0
    private(set) var addedCount = 0
    private(set) var isAdding = false
    /// Set while the Remove all blocks question is on screen.
    private(set) var removeCount: Int?
    /// The move or deletion counting down, and the question before it.
    private(set) var pendingChange: PhonePendingChange?
    private(set) var seriesQuestion: PhoneSeriesQuestion?
    static let undoSeconds: TimeInterval = 10
    /// The details or the editor on screen, in one sheet (build E).
    private(set) var sheet: EventSheet?
    /// What to do once the sheet has gone: a system screen or the series
    /// question cannot show while the sheet is still on screen.
    @ObservationIgnored private var afterSheet: (() -> Void)?

    @ObservationIgnored private let bridge = CalendarBridge()
    /// The days My day has read. Watched day by day, not through the model.
    let dayStore = DayStore()
    /// Build 10A.2: answers sent from Holds, shown until the calendar on this
    /// iPhone catches up.
    @ObservationIgnored private var answerOverrides = AnswerOverrides()
    /// Today and tomorrow for the My day widget (build 5B).
    @ObservationIgnored private let widgetFeed = WidgetFeed()
    /// Set at the end of init: the app's own launch reads calendars before
    /// iOS has said whether Holds is on screen.
    @ObservationIgnored private var isLaunched = false
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    /// Build 1.0.1: at midnight the grid redraws, so "today" in the row of
    /// days moves with the red line (the Mac has had this since stage 3).
    @ObservationIgnored private var dayObserver: NSObjectProtocol?
    @ObservationIgnored private var storeReloadGate: Task<Void, Never>?
    @ObservationIgnored private var storeReloadPending = false
    /// The engine runs only after the person agreed to add blocks.
    @ObservationIgnored private var engineEnabled: Bool
    /// The reminders last read; nil before the first read of this launch, so
    /// the widget keeps the ones it has meanwhile.
    @ObservationIgnored private var reminderCache: [ReminderItem]?
    /// Reminders ticked in the last 0.6 s, waiting to be written as done.
    @ObservationIgnored private var tickTasks: [String: Task<Void, Never>] = [:]

    private enum Keys {
        static let sources = "sourceCalendarIDs"
        static let book = "sourceBook"
        static let target = "targetCalendarID"
        static let title = "blockTitle"
        static let skipAllDay = "skipAllDay"
        static let skipFree = "skipFree"
        static let skipDeclined = "skipDeclined"
        static let onboarded = "onboarded"
        static let paused = "paused"
        static let waitingDeletes = "waitingDeleteNonces"
        static let backgroundLog = "backgroundLog"
        static let lastBackground = "lastBackgroundRun"
        static let showReminders = "showReminders"
        static let notifiesMeetings = "notifiesWorkMeetings"
        static let notificationsOffered = "workNotificationsOffered"
        /// Build 6G, the same keys as on the Mac.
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
        /// The work calendar here was picked by hand: no calendar here has the shared name.
        static let targetPicked = "targetPicked"
        static let newPlans = "newPlanDefault"
    }

    init() {
        google = GoogleAccount(config: GoogleClientConfig.bundled())
        let defaults = UserDefaults.standard
        let title = defaults.string(forKey: Keys.title) ?? "Busy 🔒"
        let onboarded = defaults.bool(forKey: Keys.onboarded)
        let savedBook = defaults.data(forKey: Keys.book).flatMap { try? JSONDecoder().decode(SourceBook.self, from: $0) }
        book = savedBook ?? SourceBook()
        bookReady = savedBook != nil
        targetID = defaults.string(forKey: Keys.target)
        newPlans = defaults.data(forKey: Keys.newPlans).flatMap { try? JSONDecoder().decode(NewPlanDefault.self, from: $0) } ?? NewPlanDefault()
        blockTitle = title
        titleDraft = title
        skipAllDay = defaults.object(forKey: Keys.skipAllDay) as? Bool ?? true
        skipFree = defaults.object(forKey: Keys.skipFree) as? Bool ?? true
        skipDeclined = defaults.object(forKey: Keys.skipDeclined) as? Bool ?? true
        isOnboarded = onboarded
        isPaused = defaults.bool(forKey: Keys.paused)
        showReminders = defaults.bool(forKey: Keys.showReminders)
        notifiesMeetings = defaults.bool(forKey: Keys.notifiesMeetings)
        notificationsOffered = defaults.bool(forKey: Keys.notificationsOffered)
        showWeekNumbers = WeekPrefs.showsNumbers(in: defaults)
        weekStart = WeekPrefs.start(in: defaults)
        sharedTarget = defaults.string(forKey: Keys.sharedTarget)
        settingsSyncedAt = defaults.object(forKey: Keys.setupSynced) as? Date
        blocksWaitFor = defaults.string(forKey: Keys.blocksWait)
        foundOnDeviceID = defaults.string(forKey: Keys.mainCalendar)
        targetMark = defaults.data(forKey: Keys.targetMark).flatMap { try? JSONDecoder().decode(WorkCalendarMark.self, from: $0) }
        engineEnabled = onboarded
        // Build 6G: the shared setup, also before calendar access, so
        // "Use your Mac setup?" can be the first screen on a new iPhone.
        cloud.onChange = { [weak self] remote in
            self?.refreshCloudState()
            self?.syncSetup(remote)
            self?.syncNewPlans()
        }
        cloud.start()
        refreshCloudState()
        refresh()
        syncSetup()
        dayStore.loader = { [weak self] start, end in
            self?.dayItems(from: start, to: end)
        }
        dayStore.openReminder = { [weak self] reminder in
            self?.reminderSheet = reminder
        }
        dayStore.tickReminder = { [weak self] reminder in
            self?.tickReminder(reminder)
        }
        dayStore.moveReminder = { [weak self] reminder, due in
            self?.moveReminder(reminder, to: due)
        }
        isLaunched = true
        startConnection()
        startNotifications()
    }

    // MARK: Access

    /// Asks only from a button: the system shows its prompt once.
    func requestAccess() async {
        if access != .full {
            access = await bridge.requestFullAccess()
        }
        refresh()
    }

    /// Launch and every return to the front: access may have changed in
    /// Settings, and coming back is a good moment to sync.
    func becameActive() {
        // iOS may launch Holds straight into the background for a background
        // run (build G): the screen's own start must not begin a normal pass
        // then, with its 20-second wait. That run is `backgroundRefresh`.
        guard UIApplication.shared.applicationState != .background else { return }
        Task { await refreshNotificationAccess() }
        // A read older than a day takes its places away, as on the Mac.
        dayStore.places.set(google.meetings?.freshPlaces() ?? [])
        refresh()
        if engine == nil {
            restartEngine()
        } else {
            engine?.syncNow()
        }
    }

    func refresh() {
        access = CalendarBridge.access
        guard access == .full else {
            calendars = []
            stopEngine()
            dayStore.reloadAll()
            return
        }
        observeStore()
        reloadCalendars()
    }

    func openSettingsApp() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func observeStore() {
        guard storeObserver == nil else { return }
        storeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: bridge.store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.storeChanged() }
        }
        dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dayStore.reloadAll() }
        }
    }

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

    /// Also on every calendar change, so My day follows it.
    private func reloadCalendars() {
        defer {
            dayStore.reloadAll()
            reloadReminders()
        }
        calendars = bridge.calendars().map {
            PhoneCalendar(
                id: $0.calendarIdentifier,
                title: $0.title,
                account: $0.source.title,
                isWritable: $0.allowsContentModifications
            )
        }
        updateSources()
        followWorkCalendar()
        // The card over the day names the number of blocks still to add.
        if isLaunched, blocksWait { preparePreview() }
        // The widget follows every change while Holds is on screen: those
        // redraws cost the widget nothing (build 5B). In the background it
        // gets one snapshot after the pass instead.
        if isLaunched, UIApplication.shared.applicationState == .active {
            publishWidget()
        }
    }

    // MARK: Reminders (build 5E)

    /// Access to reminders was refused or limited: Settings says so.
    var remindersBlocked: Bool {
        let access = CalendarBridge.remindersAccess
        return access == .denied || access == .restricted || access == .writeOnly
    }

    /// The system calendar with the first weekday from Settings, for Month.
    var weekCalendar: Calendar {
        weekStart.calendar()
    }

    func setShowWeekNumbers(_ on: Bool) {
        showWeekNumbers = on
        defaults.set(on, forKey: WeekPrefs.numbersKey)
        syncSetup()
    }

    func setWeekStart(_ start: WeekStart) {
        weekStart = start
        defaults.set(start.rawValue, forKey: WeekPrefs.startKey)
        syncSetup()
    }

    /// The switch in Settings. Turning it on asks for access the first time.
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
        // The widget learns the switch at once (6K); the reminders follow.
        publishWidget()
    }

    /// Reads the reminders with a time from 45 days back to 400 ahead, the
    /// stretch My day can show, and hands them to the days and the widget.
    func reloadReminders() {
        guard showReminders, CalendarBridge.remindersAccess == .full else {
            reminderCache = []
            dayStore.setReminders([])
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
            guard showReminders, found != reminderCache else { return }
            reminderCache = found
            dayStore.setReminders(shownReminders(found))
            if UIApplication.shared.applicationState == .active {
                publishWidget()
            }
        }
    }

    /// A tap on a reminder's circle (build 5F, mockup "Tap the circle"): a
    /// check at once, written as done after 0.6 s. A second tap before then
    /// takes the check back and nothing is written.
    func tickReminder(_ reminder: ReminderItem) {
        let ticks = dayStore.ticks
        if let pending = tickTasks.removeValue(forKey: reminder.id) {
            pending.cancel()
            ticks.set(reminder.id, on: false)
            return
        }
        ticks.set(reminder.id, on: true)
        tickTasks[reminder.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            tickTasks[reminder.id] = nil
            dayStore.ticks.set(reminder.id, on: false)
            completeReminder(reminder)
        }
    }

    /// "Mark as done" in the reminder's sheet: completed in Reminders itself.
    func completeReminder(_ reminder: ReminderItem) {
        do {
            try bridge.completeReminder(id: reminder.id)
        } catch {
            message = "Couldn't mark “\(reminder.title)” as done: it changed a moment ago."
        }
        reminderSheet = nil
        reminderCache = reminderCache?.filter { $0.id != reminder.id }
        dayStore.setReminders(shownReminders(reminderCache ?? []))
        publishWidget()
    }

    /// A reminder dragged to a new time (build 6L, mockup S6lOnbWidget): it
    /// stands there at once, and the move is written after the same 10-second
    /// undo ring as a plan's. The pill says "… moves to 16:30".
    func moveReminder(_ reminder: ReminderItem, to newDue: Date) {
        guard abs(newDue.timeIntervalSince(reminder.due)) >= 60 else { return }
        message = nil
        let info = MoveInfo(eventID: reminder.id, calendarID: "", occurrenceStart: reminder.due,
                            occurrenceEnd: reminder.due, isRecurring: false)
        startCountdown(title: reminder.title, info: info, newStart: newDue, futureEvents: false, reminder: reminder)
    }

    /// The reminders as My day shows them: one still counting down to its
    /// move already stands at its new time.
    private func shownReminders(_ list: [ReminderItem]) -> [ReminderItem] {
        guard let change = pendingChange, let moving = change.reminder, let newDue = change.newStart else { return list }
        return list.map { $0.id == moving.id ? $0.moved(to: newDue) : $0 }
    }

    // MARK: Calendars

    var targetCalendar: PhoneCalendar? {
        calendars.first { $0.id == targetID }
    }

    /// Stage 7, build 7A (Anton 2026-11-29 22:03): Holds writes blocks to
    /// the work calendar chosen, any name; Remove all blocks works there too.
    var writesBlocks: Bool {
        hasWorkCalendar
    }

    /// This iPhone has no copy of the work calendar, and the person chose the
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

    /// Blocks can go only into a calendar Holds may write to.
    var targetChoices: [PhoneCalendar] {
        calendars.filter(\.isWritable)
    }

    /// The target is left out, so it can never be copied onto itself.
    var sourceChoices: [PhoneCalendar] {
        calendars.filter { $0.id != targetID }
    }

    static let deviceName = "iPhone"

    /// Calendars on this iPhone that are linked to a source.
    var sourceIDs: Set<String> {
        Set(book.linkedCalendarIDs(sourceStates))
    }

    /// Selected personal calendars that exist on this iPhone right now.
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

    /// Sources with no calendar on this iPhone, for Settings.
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

    /// Finds every source on this iPhone again. Moves the old list of
    /// calendar ids over once, and restarts the sync when what was found changes.
    private func updateSources() {
        guard access == .full, !calendars.isEmpty else { return }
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
        NewPlanSources(book: book, states: sourceStates, writable: planCalendars.map(\.id))
    }

    /// nil: not chosen yet, or nothing here can take a plan.
    var newPlanCalendar: PhoneCalendar? {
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
        chooseNewPlans(key: key)
    }

    func chooseNewPlans(key: String) {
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
        access == .full && hasWorkCalendar && !activeSourceIDs.isEmpty
    }

    /// There is a day to show, also without a work calendar: hiding the
    /// person's own plans then would look as if they were gone.
    var showsDay: Bool {
        access == .full && (hasWorkCalendar || !activeSourceIDs.isEmpty)
    }

    /// The card over the day. The one about an ended sign-in comes first.
    var dayGap: DayGap? {
        guard access == .full, !isCutOff else { return nil }
        return DayGap.of(hasPersonal: !activeSourceIDs.isEmpty, hasWork: hasWorkCalendar)
    }

    /// The next card, once no calendar is missing.
    var setupStep: SetupStep? {
        guard access == .full, !isCutOff, dayGap == nil else { return nil }
        return SetupStep.next(blocksWait: blocksWait, isCounted: !worksOnlyInGoogle || isGoogleCounted,
                              isBlocking: engine?.lastPassAt != nil && google.isWorkAccountSignedIn,
                              worksOnlyInGoogle: worksOnlyInGoogle, notifies: notifiesMeetings,
                              wasOffered: notificationsOffered)
    }

    /// Build 6V.1: the sync also runs with no personal calendar left, while
    /// the blocks of a removed one may still sit in the work calendar.
    var needsEngine: Bool {
        access == .full && hasWorkCalendar && (!activeSourceIDs.isEmpty || !book.removedKeys.isEmpty)
    }

    // MARK: Choices, shared by onboarding and Settings

    func setTarget(_ id: String) {
        workCalendarNote = nil
        chooseTarget(id, waits: false)
    }

    private func chooseTarget(_ id: String, waits: Bool) {
        if let key = sourceKeys[id] { book.remove(key) }
        targetID = id
        // A calendar on this iPhone takes over from the account.
        google.stopUsingAsWorkCalendar()
        setBlocksWait(waits)
        if let title = calendars.first(where: { $0.id == id })?.title { pickTarget(title) }
        commitSources()
    }

    /// While testing, the work calendar step starts on the test calendar.
    func preselectTestTarget() {
        guard targetID == nil, let test = calendars.first(where: { $0.title == Self.testCalendarTitle }) else { return }
        setTarget(test.id)
    }

    /// Ticking takes over a source from the Mac with the same name;
    /// unticking removes the source everywhere and clears its blocks.
    func toggleSource(_ id: String) {
        if let key = sourceKeys[id] {
            // Onboarding shows the choice on the same screen instead.
            if isOnboarded, asksBeforeTurningOff(key) { return }
            book.remove(key)
        } else if let calendar = calendars.first(where: { $0.id == id }) {
            keepOnlyCalendar()
            freshTicks.insert(id)
            book.add(LocalCalendar(id: calendar.id, title: calendar.title), states: sourceStates,
                     device: Self.deviceName)
        }
        commitSources()
    }

    func setSkip(allDay: Bool? = nil, free: Bool? = nil, declined: Bool? = nil) {
        if let allDay { skipAllDay = allDay }
        if let free { skipFree = free }
        if let declined { skipDeclined = declined }
        save()
        restartEngine()
        syncSetup()
    }

    /// An empty name keeps the old one.
    func commitTitle() {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            titleDraft = blockTitle
            return
        }
        guard trimmed != blockTitle else { return }
        blockTitle = trimmed
        titleDraft = trimmed
        save()
        restartEngine()
        syncSetup()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        defaults.set(paused, forKey: Keys.paused)
        engine?.setPaused(paused)
    }

    func syncNow() {
        message = nil
        noteOffline()
        engine?.syncNow()
    }

    private func save() {
        // The old list stays written, so an older build still finds the
        // calendars. Not before the book is ready: it would empty the list.
        if bookReady { defaults.set(Array(sourceIDs), forKey: Keys.sources) }
        defaults.set(targetID, forKey: Keys.target)
        defaults.set(blockTitle, forKey: Keys.title)
        defaults.set(skipAllDay, forKey: Keys.skipAllDay)
        defaults.set(skipFree, forKey: Keys.skipFree)
        defaults.set(skipDeclined, forKey: Keys.skipDeclined)
    }

    // MARK: Onboarding

    /// Reads the next 30 days without writing anything: every upcoming plan
    /// that gets a block (shown as pairs, whether its block exists yet or
    /// not), and how many blocks adding will create.
    func preparePreview() {
        guard isConfigured else {
            previewPairs = []
            previewCount = 0
            previewNewCount = 0
            return
        }
        let now = Date()
        let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
        do {
            let snapshot = try bridge.snapshot(sourceIDs: activeSourceIDs, keys: sourceKeys, targetID: readTargetID, from: now, to: end)
            let window = settings(from: now, to: end)
            let target = worksOnlyInGoogle
                ? WorkMeetings.merge(device: [], google: google.meetings, maxAge: meetingsMaxAge) : snapshot.target
            // DayModel marks each personal plan blocked, pending or skipped by a rule.
            let plans = DayModel.items(sources: snapshot.sources, target: target, settings: window, from: now, to: end)
                .filter { $0.kind == .personal(.blocked) || $0.kind == .personal(.pending) }
            previewCount = plans.count
            previewPairs = plans.prefix(3).map {
                PreviewPair(title: $0.title.isEmpty ? "(No title)" : $0.title, interval: $0.interval)
            }
            previewNewCount = SyncPlanner.plan(sources: snapshot.sources, target: target, settings: window).create.count
            message = nil
        } catch {
            previewPairs = []
            previewCount = 0
            previewNewCount = 0
            message = "\(error)"
        }
    }

    /// "Add blocks": the first moment Holds writes. Runs one pass to the end,
    /// then counts what is in the target calendar.
    func addBlocks() async {
        commitTitle()
        isAdding = true
        let end = Date().addingTimeInterval(Double(Self.daysAhead) * 86_400)
        let before = targetID.flatMap { try? bridge.countBlocks(targetID: $0, from: Date(), to: end) } ?? 0
        engineEnabled = true
        restartEngine()
        if let engine {
            await engine.runOnce(.start, deferDeletes: false)
        }
        if worksOnlyInGoogle {
            addedCount = engine?.lastChanges.created ?? 0
        } else if writesBlocks, let targetID {
            let after = (try? bridge.countBlocks(targetID: targetID, from: Date(), to: end)) ?? before
            addedCount = max(after - before, 0)
        } else {
            addedCount = 0
        }
        isAdding = false
        go(to: .done)
    }

    /// One onboarding move (6L). When the direction changes, the screen on
    /// show first takes the new side to leave by, then the step changes, so
    /// Back slides to the right and Continue to the left, as in iOS.
    func go(to next: OnboardingStep) {
        let back = next.rawValue < step.rawValue
        guard back != stepBack else {
            step = next
            return
        }
        stepBack = back
        DispatchQueue.main.async { [weak self] in
            self?.step = next
        }
    }

    /// Back and the swipe from the left edge (6L). Not while blocks are added.
    func goBack() {
        guard !isAdding, let previous = step.previous else { return }
        go(to: previous)
    }

    func finishOnboarding() {
        isOnboarded = true
        defaults.set(true, forKey: Keys.onboarded)
        // Build 6G: set up by hand, not from the Mac: this setup is shared now.
        if !defaults.bool(forKey: Keys.setupJoined) { startFresh() }
        syncSetup()
    }

    private func settings(from: Date, to: Date) -> SyncSettings {
        SyncSettings(
            blockTitle: blockTitle,
            visibleSourceIDs: Set(activeKeys),
            windowStart: from,
            windowEnd: to,
            skipAllDay: skipAllDay,
            skipFree: skipFree,
            skipDeclined: skipDeclined
        )
    }

    // MARK: My day

    /// Build 10A.2: an answer Google has kept shows in the grid at once,
    /// before the calendar on this iPhone catches up. `google` is Google's
    /// word for it ("accepted", "tentative", ...).
    func noteAnswer(_ google: String, on item: DayItem, others: String? = nil, onlyNotAnswered: Bool = false) {
        guard let answer = MyAnswer(google: google), let id = item.eventID else { return }
        // Build 10A.2b: the other dates still to come first, then this one,
        // which wins. "Accept the others" leaves dates already answered alone.
        if let others, let rest = MyAnswer(google: others) {
            answerOverrides.setSeries(rest, for: id, from: Date(), onlyNotAnswered: onlyNotAnswered)
        }
        answerOverrides.set(answer, for: id)
        updateMeetingAlerts()
        dayStore.reloadAll()
    }

    /// One stretch of My day, merged as on the Mac: each personal plan once,
    /// with its block as a status. nil when the calendars could not be read.
    func dayItems(from start: Date, to end: Date) -> [DayItem]? {
        guard showsDay else { return [] }
        do {
            let snapshot = try bridge.snapshot(sourceIDs: activeSourceIDs, keys: sourceKeys, targetID: readTargetID, from: start, to: end)
            let target = WorkMeetings.merge(device: snapshot.target, google: google.meetings, maxAge: meetingsMaxAge)
            answerOverrides.prune(target: target)
            return DayModel.items(sources: snapshot.sources, target: target,
                                  settings: settings(from: start, to: end), from: start, to: end,
                                  answers: answerOverrides.answers(for: target), extraBlocks: googleBlocks,
                                  hasWorkCalendar: hasWorkCalendar)
        } catch {
            return nil
        }
    }

    // MARK: Event actions

    /// A tap or a menu line on an event in My day.
    func perform(_ action: EventAction, on item: DayItem) {
        switch action {
        case .showDetails:
            guard settlePending(for: item) else { return }
            if item.isGoogleOnly {
                showMeeting(item)
                return
            }
            guard let event = ekEvent(for: item) else { return }
            sheet = .details(EventDetails(item: item, event: event))
        case .edit:
            guard settlePending(for: item) else { return }
            if item.move != nil {
                openEditor(for: item, back: nil)
            } else {
                // Work meetings and plans Holds can't change: Apple's editor.
                guard let event = ekEvent(for: item) else { return }
                commitPendingChange()
                SystemEventScreens.edit(event, store: bridge.store)
            }
        case .moveLater(let minutes):
            guard let info = item.move else { return }
            request(item, info: info, newStart: info.occurrenceStart.addingTimeInterval(Double(minutes) * 60))
        case .moveTo(let newStart):
            guard let info = item.move else { return }
            request(item, info: info, newStart: newStart)
        case .delete:
            guard let info = item.move else { return }
            request(item, info: info, newStart: nil)
        }
    }

    /// A new hour-long plan at `start`, in Holds' own editor (decision
    /// 2026-11-25). Nothing is saved until the person taps Add; the engine
    /// then blocks it.
    func createPlan(at start: Date) {
        let calendarID: String
        switch newPlans.place(in: newPlanSources) {
        case .noCalendar:
            message = NewPlanText.noCalendar
            return
        case .ask:
            commitPendingChange()
            message = nil
            sheet = .newPlans(newPlanQuestion, start: start)
            return
        case .calendar(let item):
            calendarID = item.calendarID
        }
        commitPendingChange()
        message = nil
        sheet = .editor(PlanDraft(editing: nil, item: nil, back: nil, title: "", start: start,
                                  end: start.addingTimeInterval(3600), calendarID: calendarID,
                                  isRecurring: false))
    }

    /// The answer, then the plan that was waiting for it, in the same sheet.
    func answerNewPlans(_ calendarID: String, start: Date) {
        chooseNewPlans(calendarID)
        createPlan(at: start)
    }

    /// Personal calendars a plan can live in: the chosen ones Holds may write to.
    var planCalendars: [PhoneCalendar] {
        calendars.filter { activeSourceIDs.contains($0.id) && $0.isWritable }
    }

    // MARK: Details and editor (build E)

    /// The editor on a plan Holds may change. From the details, Cancel goes
    /// back to them.
    func openEditor(for item: DayItem, back: EventDetails?) {
        guard let info = item.move else { return }
        message = nil
        sheet = .editor(PlanDraft(editing: info, item: item, back: back, title: item.title,
                                  start: info.occurrenceStart, end: info.occurrenceEnd,
                                  calendarID: info.calendarID, isRecurring: info.isRecurring || info.isDetached))
    }

    /// Cancel in the editor: back to the details it came from, or closed.
    func cancelEditor(_ draft: PlanDraft) {
        if let back = draft.back {
            sheet = .details(back)
        } else {
            closeSheet()
        }
    }

    /// Save or Add. A new plan is written at once, as on the Mac. A change
    /// to an existing plan waits out the undo ring, after the series
    /// question for a repeating plan.
    func saveEditor(_ draft: PlanDraft, title: String, start: Date, end: Date, calendarID: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, end > start else { return }
        guard let info = draft.editing, let item = draft.item else {
            closeSheet()
            do {
                try bridge.createEvent(title: name, start: start, end: end, calendarID: calendarID)
                message = nil
                noteNewPlanWritten()
            } catch {
                message = "Couldn't add the plan: \(error)"
            }
            dayStore.reloadAll()
            return
        }
        let edit = PlanEdit(title: name, start: start, end: end,
                            calendarID: calendarID == info.calendarID ? nil : calendarID,
                            isRenamed: name != item.title)
        let unchanged = !edit.isRenamed && start == info.occurrenceStart && end == info.occurrenceEnd
            && edit.calendarID == nil
        closeSheet { [weak self] in
            guard !unchanged else { return }
            self?.requestEdit(item, info: info, edit: edit)
        }
    }

    /// "More options in Calendar…": Apple's editor, for repeats, alerts and
    /// guests. Changes not saved in Holds' editor are left behind.
    func moreOptions(_ draft: PlanDraft, title: String, start: Date, end: Date, calendarID: String) {
        closeSheet { [weak self] in
            guard let self else { return }
            commitPendingChange()
            if let item = draft.item {
                guard let event = ekEvent(for: item) else { return }
                SystemEventScreens.edit(event, store: bridge.store)
            } else {
                let event = EKEvent(eventStore: bridge.store)
                event.calendar = bridge.store.calendar(withIdentifier: calendarID)
                event.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                event.startDate = start
                event.endDate = end > start ? end : start.addingTimeInterval(3600)
                SystemEventScreens.edit(event, store: bridge.store)
            }
        }
    }

    /// A meeting only Google has yet: the sheet opens at once from the last
    /// read, then takes the place, call link and guests when Google answers,
    /// if the same meeting is still open.
    private func showMeeting(_ item: DayItem) {
        guard let id = item.eventID, let summary = google.meetingSummary(id: id) else {
            message = "Couldn't open this event: it changed a moment ago. Try again."
            dayStore.reloadAll()
            return
        }
        message = nil
        sheet = .details(meetingCard(item, summary))
        Task { [weak self] in
            guard let full = await self?.google.meetingDetails(id: id), let self,
                  case .details(let shown) = self.sheet, shown.item == item else { return }
            self.sheet = .details(self.meetingCard(item, full))
        }
    }

    private func meetingCard(_ item: DayItem, _ meeting: MeetingInfo) -> EventDetails {
        EventDetails(item: item, meeting: meeting, calendarTitle: targetCalendar?.title ?? (worksOnlyInGoogle ? "Google" : ""),
                     accountTitle: targetCalendar?.account ?? google.signedInAddress ?? "")
    }

    /// A line in the details: the sheet closes first, then the action runs
    /// as from the long-press menu (series question, undo ring).
    func detailsAction(_ action: EventAction, on item: DayItem) {
        closeSheet { [weak self] in self?.perform(action, on: item) }
    }

    /// "Open in Calendar" on a plan Holds can't change: Apple's editor.
    func openInCalendar(_ item: DayItem) {
        closeSheet { [weak self] in
            guard let self, let event = ekEvent(for: item) else { return }
            commitPendingChange()
            SystemEventScreens.edit(event, store: bridge.store)
        }
    }

    func closeSheet(then action: (() -> Void)? = nil) {
        afterSheet = action
        if sheet == nil {
            sheetDidClose()
        } else {
            sheet = nil
        }
    }

    /// Swiped down by the person: nothing waits for it. A sheet Holds closed
    /// itself is already nil here, so what waits for it is kept.
    func sheetWasSwipedAway() {
        guard sheet != nil else { return }
        afterSheet = nil
        sheet = nil
    }

    /// From the sheet's own dismissal: runs what was waiting for it.
    func sheetDidClose() {
        let action = afterSheet
        afterSheet = nil
        action?()
    }

    /// A plan still counting down cannot be opened as it was: it is written
    /// first, and the person opens it again from its new place.
    private func settlePending(for item: DayItem) -> Bool {
        guard let change = pendingChange, let info = item.move, change.info == info else { return true }
        commitPendingChange()
        message = "“\(change.title)” was just changed. Open it again to see it."
        return false
    }

    private func requestEdit(_ item: DayItem, info: MoveInfo, edit: PlanEdit) {
        message = nil
        if info.isRecurring {
            seriesQuestion = PhoneSeriesQuestion(title: edit.title, info: info, newStart: edit.start, edit: edit,
                                                 repeats: repeatPattern(info))
            updateMark()
        } else {
            startCountdown(title: edit.title, info: info, newStart: edit.start, futureEvents: false, edit: edit)
        }
    }

    /// How often a repeating plan repeats, read fresh for the question;
    /// nil when the calendar can't say it simply or the plan is gone.
    private func repeatPattern(_ info: MoveInfo) -> RepeatPattern? {
        let ref = EventRef(calendarID: info.calendarID, eventID: info.eventID, occurrenceStart: info.occurrenceStart)
        return bridge.event(for: ref).flatMap { RepeatPattern(event: $0) }
    }

    private func ekEvent(for item: DayItem) -> EKEvent? {
        guard let ref = item.ref, let event = bridge.event(for: ref) else {
            message = "Couldn't open this event: it changed a moment ago. Try again."
            dayStore.reloadAll()
            return nil
        }
        message = nil
        return event
    }

    private func request(_ item: DayItem, info: MoveInfo, newStart: Date?) {
        message = nil
        if info.isRecurring {
            seriesQuestion = PhoneSeriesQuestion(title: item.title, info: info, newStart: newStart,
                                                 repeats: repeatPattern(info))
            updateMark()
        } else {
            startCountdown(title: item.title, info: info, newStart: newStart, futureEvents: false)
        }
    }

    /// nil means Cancel.
    func answerSeries(futureEvents: Bool?) {
        guard let question = seriesQuestion else { return }
        seriesQuestion = nil
        updateMark()
        guard let futureEvents else { return }
        startCountdown(title: question.title, info: question.info, newStart: question.newStart,
                       futureEvents: futureEvents, edit: question.edit)
    }

    func undoChange() {
        let wasReminder = pendingChange?.reminder != nil
        pendingChange = nil
        updateMark()
        // A reminder goes back to its time (6L).
        if wasReminder { dayStore.setReminders(reminderCache ?? []) }
    }

    /// At the end of the countdown, and when Holds leaves the screen: iOS may
    /// stop the app in the background, and the person still wanted the change.
    func commitPendingChange() {
        guard let change = pendingChange else { return }
        pendingChange = nil
        updateMark()
        if let reminder = change.reminder, let newDue = change.newStart {
            do {
                try bridge.moveReminder(id: reminder.id, to: newDue)
                reminderCache = reminderCache?.map { $0.id == reminder.id ? $0.moved(to: newDue) : $0 }
            } catch {
                message = "Couldn't move “\(change.title)”: it changed a moment ago."
            }
            dayStore.setReminders(reminderCache ?? [])
            publishWidget()
            return
        }
        do {
            if let edit = change.edit {
                try bridge.updateEvent(change.info, title: edit.title, start: edit.start, end: edit.end,
                                       futureEvents: change.futureEvents, calendarID: edit.calendarID)
            } else if let newStart = change.newStart {
                try bridge.moveEvent(change.info, to: newStart, futureEvents: change.futureEvents)
            } else {
                try bridge.deleteEvent(change.info, futureEvents: change.futureEvents)
            }
        } catch {
            message = "Couldn't change “\(change.title)”: \(error)"
        }
        dayStore.reloadAll()
    }

    private func startCountdown(title: String, info: MoveInfo, newStart: Date?, futureEvents: Bool,
                                edit: PlanEdit? = nil, reminder: ReminderItem? = nil) {
        // One change at a time: an earlier one still counting down is written now.
        commitPendingChange()
        let change = PhonePendingChange(title: title, info: info, newStart: newStart, futureEvents: futureEvents,
                                        deadline: Date().addingTimeInterval(Self.undoSeconds), edit: edit,
                                        reminder: reminder)
        pendingChange = change
        updateMark()
        if reminder != nil { dayStore.setReminders(shownReminders(reminderCache ?? [])) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard let self, self.pendingChange?.id == change.id else { return }
            self.commitPendingChange()
        }
    }

    private func updateMark() {
        if let question = seriesQuestion {
            dayStore.changing.set(question.info, newStart: question.newStart, newEnd: question.edit?.end,
                                  newTitle: question.edit?.title)
        } else if let change = pendingChange, change.reminder == nil {
            // A reminder is not an event: it stands at its new time instead (6L).
            dayStore.changing.set(change.info, newStart: change.newStart, newEnd: change.edit?.end,
                                  newTitle: change.edit?.title)
        } else {
            dayStore.changing.set(nil, newStart: nil)
        }
    }

    // MARK: Background (build G)

    /// The last background runs, newest last, for the temporary rows in
    /// Settings. Kept between launches; the 200 newest lines (build G1).
    private(set) var backgroundLog: [String] = UserDefaults.standard.stringArray(forKey: Keys.backgroundLog) ?? []
    private(set) var lastBackgroundRun: Date? = UserDefaults.standard.object(forKey: Keys.lastBackground) as? Date

    /// One pass while iOS lets Holds run in the background. The engine is
    /// started for it if the app was not open, and stopped again afterwards,
    /// so nothing else waits in the background.
    func backgroundRefresh() async {
        let started = Date()
        lastBackgroundRun = started
        defaults.set(started, forKey: Keys.lastBackground)
        refresh()
        guard isOnboarded, engineEnabled, isConfigured else {
            noteBackground("Background run skipped: Holds is not set up")
            return
        }
        if engine == nil { restartEngine() }
        guard let engine else { return }
        // Build G1: what this run can see, read separately just before the pass.
        noteBackground("Background run. \(readout())")
        await engine.runOnce(.background, deferDeletes: true)
        await notifier.settle()
        defaults.set(Array(engine.waitingDeleteNonces), forKey: Keys.waitingDeletes)
        publishWidget()
        if UIApplication.shared.applicationState != .active {
            stopEngine()
        }
    }

    /// Build G1: one line on what the calendars look like right now. The
    /// phone's lock state, the calendars, the plans read per chosen calendar,
    /// and the blocks in the target, with how many come from the chosen calendars.
    func readout() -> String {
        let lock = UIApplication.shared.isProtectedDataAvailable ? "unlocked" : "locked"
        let state: String
        switch UIApplication.shared.applicationState {
        case .active: state = "on screen"
        case .inactive: state = "inactive"
        case .background: state = "in background"
        @unknown default: state = "unknown"
        }
        guard hasWorkCalendar else { return "Phone \(lock), \(state), no work calendar" }
        let now = Date()
        let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
        do {
            let snapshot = try bridge.snapshot(sourceIDs: activeSourceIDs, keys: sourceKeys, targetID: readTargetID, from: now, to: end)
            let perCalendar = activeSourceIDs.map { id in
                let title = calendars.first { $0.id == id }?.title ?? "?"
                let count = snapshot.sources.filter { $0.sourceID == sourceKeys[id] && !$0.hasHoldsMarker }.count
                return "\(title) \(count)"
            }
            let markers = snapshot.target.compactMap { Marker(notes: $0.notes) }
            let fromChosen = markers.filter { activeKeys.contains($0.sourceID) }.count
            return "Phone \(lock), \(state). \(calendars.count) calendars visible, \(activeSourceIDs.count) chosen. "
                + "Plans read: \(perCalendar.joined(separator: ", ")). "
                + "Target: \(snapshot.target.count) events, \(markers.count) Holds blocks, \(fromChosen) of them from chosen calendars"
        } catch {
            return "Phone \(lock), \(state). Read failed: \(error)"
        }
    }

    /// A pass that changed something, or any background pass. "In sync"
    /// passes on screen are left out, so the log keeps a day.
    private func noteEngine(_ text: String) {
        let isBackground = text.contains("(background)")
        guard isBackground || !(text.hasSuffix("in sync") || text.hasPrefix("Started") || text == "Stopped") else {
            return
        }
        noteBackground(text)
    }

    /// Build G1: the app came onto the screen.
    func noteOpened() {
        noteBackground("Opened. \(readout())")
    }

    /// Stage 5, trial build: one pass for the "Sync Holds" action. Off screen
    /// it works like a background run (deletions wait for the next run) and,
    /// for now, skips while the iPhone is locked. On screen it is a normal
    /// pass. Everything goes into the background log.
    func syncFromShortcut() async -> String {
        let onScreen = UIApplication.shared.applicationState == .active
        refresh()
        noteBackground("Shortcut run. \(readout())")
        guard isOnboarded, engineEnabled, isConfigured else {
            noteBackground("Shortcut run skipped: Holds is not set up")
            return "Holds isn't set up yet. Open Holds to finish setting it up."
        }
        if !onScreen, !UIApplication.shared.isProtectedDataAvailable {
            noteBackground("Shortcut run skipped: iPhone is locked")
            return "Your iPhone is locked. Unlock it and ask again."
        }
        if engine == nil { restartEngine() }
        guard let engine else { return "Holds couldn't start syncing. Open Holds to check." }
        if onScreen {
            await engine.runOnce(.manual, deferDeletes: false)
            publishWidget()
        } else {
            await engine.runOnce(.background, deferDeletes: true)
            await notifier.settle()
            defaults.set(Array(engine.waitingDeleteNonces), forKey: Keys.waitingDeletes)
            publishWidget()
        }
        let reply = Self.syncReply(engine)
        if !onScreen, UIApplication.shared.applicationState != .active {
            stopEngine()
        }
        return reply
    }

    /// What Siri says after "Sync Holds" (build 5F2): Anton found the silent
    /// run confusing on 2026-11-27.
    private static func syncReply(_ engine: SyncEngine) -> String {
        if engine.isPaused { return "Holds is paused. Resume it in Holds Settings." }
        if engine.lastError != nil { return "Couldn't read your calendars just now. Nothing was removed." }
        if let held = engine.heldBackDeletes {
            return "Holds held back \(counted(held, "removal")) because it looks like a mass delete. Open Holds to check."
        }
        let changes = engine.lastChanges
        var parts: [String] = []
        if changes.created > 0 { parts.append("blocked \(counted(changes.created, "new plan"))") }
        if changes.deleted > 0 { parts.append("removed \(counted(changes.deleted, "block"))") }
        if changes.renamed > 0 { parts.append("renamed \(counted(changes.renamed, "block"))") }
        var reply = parts.isEmpty ? "Holds is in sync." : sentence(parts)
        if changes.waiting > 0 {
            let verb = changes.waiting == 1 ? "waits" : "wait"
            reply += " \(counted(changes.waiting, "removal").capitalizedFirst) \(verb) for the next sync."
        }
        return reply
    }

    private static func counted(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    /// "Blocked 1 new plan, removed 2 blocks."
    private static func sentence(_ parts: [String]) -> String {
        parts.joined(separator: ", ").capitalizedFirst + "."
    }

    /// When Holds leaves the screen: the next background run is asked for.
    func scheduleBackgroundRefresh() {
        guard isOnboarded else { return }
        if let problem = BackgroundRefresh.schedule() {
            noteBackground("Left the screen. Couldn't ask iOS for a background run: \(problem)")
        } else {
            noteBackground("Left the screen. Asked iOS for a background run in 15 minutes or later")
        }
    }

    func noteBackground(_ text: String, at date: Date = Date()) {
        let stamp = date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        backgroundLog.append("\(stamp) · \(text)")
        if backgroundLog.count > 200 { backgroundLog.removeFirst(backgroundLog.count - 200) }
        defaults.set(backgroundLog, forKey: Keys.backgroundLog)
    }

    // MARK: Add plan from Shortcuts and Siri (build 5C)

    /// The calendars "Add plan" offers, in the order of the list.
    func shortcutCalendars() -> [PlanCalendarEntity] {
        newPlanSources.here.compactMap { item in
            calendars.first { $0.id == item.calendarID }
                .map { PlanCalendarEntity(id: item.key, title: $0.title, account: $0.account) }
        }
    }

    /// The calendar a shortcut names, also when it can't take plans here any
    /// more. Losing it would send the plan to the usual calendar without a
    /// word; kept, the action says that it can't add the plan.
    func shortcutCalendar(key: String) -> PlanCalendarEntity {
        if let found = shortcutCalendars().first(where: { $0.id == key }) { return found }
        let title = book.entries.first { $0.key == key }?.displayTitle ?? "Removed calendar"
        return PlanCalendarEntity(id: key, title: title, account: "Not available on this \(Self.deviceName)")
    }

    /// A plan needs only a personal calendar, as with "+" in My day.
    private var takesPlans: Bool {
        access == .full && !activeSourceIDs.isEmpty
    }

    /// The question comes only when Holds is set up: before that, the action
    /// says so instead.
    func shortcutHasToAsk() -> Bool {
        refresh()
        return isOnboarded && takesPlans && asksForNewPlans
    }

    /// The "Add plan" action: a personal plan in the calendar new plans go
    /// to, as "+" does, then one pass, so its block follows
    /// at once and the widget shows it. Returns what Siri says back.
    /// `calendarKey`: picked in the shortcut or as the answer to the question.
    func addPlanFromShortcut(title: String, start: Date, minutes: Int, calendarKey: String? = nil) async -> String {
        refresh()
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOnboarded, takesPlans else {
            return "Holds isn't set up yet. Open Holds to finish setting it up."
        }
        guard !name.isEmpty else { return "The plan needs a name." }
        let calendarID: String
        if let calendarKey {
            guard let item = newPlanSources.here.first(where: { $0.key == calendarKey }) else {
                return "Holds can't add plans to that calendar right now. Check it in Holds Settings."
            }
            calendarID = item.calendarID
        } else {
            switch newPlans.place(in: newPlanSources) {
            case .noCalendar: return "Choose a personal calendar Holds can write to in Holds Settings."
            case .ask: return NewPlanText.openToChoose
            case .calendar(let item): calendarID = item.calendarID
            }
        }
        let end = start.addingTimeInterval(Double(min(max(minutes, 5), 720)) * 60)
        do {
            try bridge.createEvent(title: name, start: start, end: end, calendarID: calendarID)
        } catch {
            noteBackground("Add plan failed: \(error)")
            return "Couldn't add the plan: \(error.localizedDescription)"
        }
        noteNewPlanWritten()
        noteBackground("Add plan: \(name), \(DayText.short(start)), \(ClockText.range(start, end))")
        _ = await syncFromShortcut()

        let added = "Added \(name): \(DayText.short(start)), \(ClockText.range(start, end))."
        let slot = Interval(start: start, end: end)
        let day = Calendar.current.startOfDay(for: start)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: day),
              let row = dayItems(from: day, to: dayEnd)?.first(where: {
                  $0.interval == slot && $0.title == name && $0.ref?.calendarID == calendarID
              })
        else { return added }
        switch row.kind {
        case .personal(.blocked): return added + " Colleagues now see that time as busy."
        case .personal(.pending): return added + " Holds will block it at work shortly."
        default: return added
        }
    }

    // MARK: Widget (build 5B)

    /// Today and tomorrow for the My day widget, from the same rows My day shows.
    func publishWidget() {
        // Personal calendars that are chosen and not here right now may only be
        // loading: the widget keeps its day then.
        guard isOnboarded, access == .full, bookReady, !activeSourceIDs.isEmpty || book.entries.isEmpty else { return }
        // The widget reads the day itself, by the same setup.
        WidgetSnapshotStore.saveSetup(WidgetSetup(
            sourceIDs: activeSourceIDs, keys: sourceKeys, visibleKeys: activeKeys, targetID: readTargetID,
            hasWorkCalendar: hasWorkCalendar,
            blockTitle: blockTitle, skipAllDay: skipAllDay, skipFree: skipFree, skipDeclined: skipDeclined,
            showReminders: showReminders))
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard let end = calendar.date(byAdding: .day, value: 2, to: today) else { return }
        // nil while not read yet in this launch: the widget keeps its own.
        let reminders: [ReminderItem]? = showReminders
            ? reminderCache?.filter { $0.due >= today && $0.due < end }
            : []
        widgetFeed.publish(dayItems(from: today, to: end), reminders: reminders)
        // The widget reads the device's calendar itself; these let it draw
        // the same meetings the app shows.
        WidgetSnapshotStore.saveMeetings(google.meetings.flatMap { StoredMeetings($0, from: today, to: end) })
    }

    /// Build 6K: the widget reads the day again right away, when Holds comes
    /// onto the screen and when it leaves it.
    func refreshWidgetNow() {
        publishWidget()
        widgetFeed.reloadNow()
    }

    /// What the widget wrote about itself, into the background log: can it
    /// read the calendars on its own (decision 3, stage 5)?
    func collectWidgetNotes() {
        for note in WidgetSnapshotStore.takeWidgetNotes() {
            noteBackground(note.text, at: note.date)
        }
    }

    /// A tap in the widget: "+" opens the New plan editor, a row opens that
    /// event's details, anything else just opens My day.
    func open(_ url: URL) {
        guard isOnboarded, access == .full else { return }
        switch WidgetLink.destination(of: url) {
        case .newPlan?:
            let now = Date()
            let nextHour = Calendar.current.dateInterval(of: .hour, for: now)?.end ?? now
            createPlan(at: nextHour)
        case .event(let ref)?:
            let calendar = Calendar.current
            let day = calendar.startOfDay(for: ref.occurrenceStart)
            guard let end = calendar.date(byAdding: .day, value: 1, to: day),
                  let item = dayItems(from: day, to: end)?.first(where: { row in
                      guard let rowRef = row.ref else { return false }
                      return rowRef.calendarID == ref.calendarID && rowRef.eventID == ref.eventID
                          && abs(rowRef.occurrenceStart.timeIntervalSince(ref.occurrenceStart)) < 1
                  })
            else {
                message = "Couldn't open this event: it changed a moment ago. Try again."
                return
            }
            perform(.showDetails, on: item)
        case .myDay?, nil:
            break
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

    /// Opens the meeting from the last read, or once the first read of this
    /// launch is in. Google is asked again either way.
    private func openMeeting(eventID: String, start: Date) {
        guard isOnboarded, access == .full else { return }
        meetingToOpen = (eventID, start, Date().addingTimeInterval(60))
        if google.alertMeetings != nil { openWaitingMeeting() }
        engine?.syncNow()
    }

    private func openWaitingMeeting() {
        guard let waiting = meetingToOpen else { return }
        meetingToOpen = nil
        guard Date() < waiting.until else { return }
        let found = google.alertMeetings?.first { $0.eventID == waiting.eventID }
        let day = Calendar.current.startOfDay(for: found?.start ?? waiting.start)
        guard let found, let end = Calendar.current.date(byAdding: .day, value: 1, to: day),
              let item = dayItems(from: day, to: end)?.first(where: { $0.eventID == found.id })
        else {
            message = SettingsText.meetingGone
            return
        }
        perform(.showDetails, on: item)
    }

    func openNotificationSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: Remove all blocks

    /// Past blocks go too, so nothing of Holds is left behind.
    private var removeRange: (from: Date, to: Date) {
        (Date().addingTimeInterval(-30 * 86_400), Date().addingTimeInterval(400 * 86_400))
    }

    /// What came of the last removal, next to its button in Settings.
    private(set) var removeMessage: String?
    /// Removing at Google takes a moment.
    private(set) var isRemoving = false

    /// Counts the blocks first, for the question.
    func prepareRemoveAll() {
        removeMessage = nil
        if worksOnlyInGoogle {
            let range = removeRange
            Task { [weak self] in
                guard let self else { return }
                if let count = await google.countOwnBlocks(from: range.from, to: range.to) {
                    removeCount = count
                } else {
                    removeMessage = "Couldn't reach Google to count the blocks. Try again."
                }
            }
            return
        }
        guard writesBlocks, let targetID else { return }
        let range = removeRange
        removeCount = (try? bridge.countBlocks(targetID: targetID, from: range.from, to: range.to)) ?? 0
    }

    func cancelRemoveAll() {
        removeCount = nil
    }

    /// Pauses first: a running engine would put the blocks straight back.
    func removeAll() {
        removeCount = nil
        if worksOnlyInGoogle {
            removeAllAtGoogle()
            return
        }
        guard writesBlocks, !isRemoving, let targetID else { return }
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
            do {
                let removed = try bridge.removeAllBlocks(targetID: targetID, from: range.from, to: range.to)
                removeMessage = "Removed \(removed) block\(removed == 1 ? "" : "s"). Holds is paused, so it won't add them back until you resume."
            } catch {
                removeMessage = "Couldn't remove blocks: \(error)"
            }
        }
    }

    private func removeAllAtGoogle() {
        guard !isRemoving else { return }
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
            let done = await google.removeOwnBlocks(from: range.from, to: range.to)
            let removed = "Removed \(done.removed) block\(done.removed == 1 ? "" : "s")."
            if done.isComplete {
                removeMessage = removed + " Holds is paused, so it won't add them back until you resume."
            } else if let left = done.left {
                removeMessage = removed + " \(left) \(left == 1 ? "is" : "are") still there. Try again."
            } else {
                removeMessage = "Couldn't reach Google. No blocks were removed."
            }
        }
    }

    // MARK: Shared setup (build 6G)

    /// Onboarding finished: this iPhone has a setup of its own.
    private var isSetUp: Bool {
        isOnboarded
    }

    /// The calendars are read, so the setup here is complete.
    private var setupReady: Bool {
        bookReady && access == .full && !calendars.isEmpty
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

    /// A work calendar chosen here: the shared one changes, unless the shared
    /// one is not on this iPhone and the choice only says which it is here.
    private func pickTarget(_ title: String) {
        let result = SharedSetup.picking(title, shared: sharedTarget, calendars: localCalendars)
        setSharedTarget(result.shared)
        defaults.set(result.picked, forKey: Keys.targetPicked)
        defaults.set(title, forKey: Keys.targetSeen)
    }

    private func setSharedTarget(_ title: String?) {
        sharedTarget = title
        defaults.set(title, forKey: Keys.sharedTarget)
    }

    /// Takes the setup from iCloud. The links to calendars on this iPhone
    /// stay; a work calendar not found here by name is left for the person.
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
        titleDraft = setup.blockTitle
        skipAllDay = setup.skipAllDay
        skipFree = setup.skipFree
        skipDeclined = setup.skipDeclined
        weekStart = WeekStart(rawValue: setup.weekStart) ?? .system
        showWeekNumbers = setup.showWeekNumbers
        defaults.set(weekStart.rawValue, forKey: WeekPrefs.startKey)
        defaults.set(showWeekNumbers, forKey: WeekPrefs.numbersKey)
        setupOffer = nil
        // Saves the book, the name and the rules, and restarts the sync.
        commitSources()
        applyingSetup = false
        noteSynced(remote.savedAt)
        // A source removed here at the same time stays removed: send that back.
        if !setup.sameSettings(as: remote) { publishSetup() }
    }

    /// "Use Mac setup": asks for calendar access, takes the setup, then goes
    /// on with the first onboarding step that still needs an answer.
    func useSetupOffer() async {
        guard let offer = setupOffer else { return }
        await requestAccess()
        guard access == .full else { return }
        setupOffer = nil
        applySetup(offer)
        // Set up already (before build 6G): the sync goes on with the new setup.
        guard !isOnboarded else { return }
        if targetCalendar == nil {
            go(to: .work)
        } else if activeSourceIDs.isEmpty {
            go(to: .personal)
        } else {
            // Reminders stay on each device, so the new one still asks (6L).
            go(to: .reminders)
        }
    }

    /// "Not now".
    func postponeSetupOffer() {
        offerPostponed = true
        setupOffer = nil
    }

    /// "Start fresh": this iPhone is set up by hand, and that setup is then shared.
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
        guard !isFindingWorkCalendar, access == .full, let address = google.signedInAddress else { return }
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
            chooseTarget(here, waits: !byHand && isOnboarded)
            workCalendarNote = WorkAccountText.picked(address)
        } else {
            guard google.useAsWorkCalendar() else {
                workCalendarNote = WorkAccountText.noAnswer
                return
            }
            // Not by hand: a calendar that is only gone for now is kept, and
            // takes over again when it is back.
            if byHand { targetID = nil }
            setBlocksWait(!byHand && isOnboarded)
            commitSources()
        }
        // The preview needs what is blocked already, and no engine runs yet.
        if !isOnboarded, worksOnlyInGoogle {
            let now = Date()
            let end = now.addingTimeInterval(Double(Self.daysAhead) * 86_400)
            _ = await google.readWorkCalendar(from: now, to: end, deviceExternalIDs: [], willWrite: false, only: true)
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
        if blocksWait { preparePreview() }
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

    /// The work calendar came to this iPhone or left it: the engine must not
    /// go on with the other way.
    private func followWorkCalendar() {
        // A locked iPhone may show only some of its calendars: what is
        // missing then says nothing, or every unlock would start the wait.
        let readable = !calendars.isEmpty && UIApplication.shared.isProtectedDataAvailable
        let isBack = DeviceReturn.cameBack(chosenID: targetID, isHere: targetCalendar != nil,
                                           anyCalendars: readable, defaults: defaults)
        if engine != nil {
            if targetCameBack || isBack || engineOnlyInGoogle != worksOnlyInGoogle { restartEngine() }
        } else if isLaunched, engineEnabled, needsEngine, UIApplication.shared.applicationState == .active {
            // Only on screen: a background launch must not begin a normal pass.
            restartEngine()
        }
        targetCameBack = false
    }

    private func restartEngine() {
        // A new choice of calendars, block name or rules changes My day too.
        dayStore.reloadAll()
        stopEngine()
        engineOnlyInGoogle = worksOnlyInGoogle
        updateMeetingAlerts()
        DeviceReturn.note(onlyThroughAccount: worksOnlyInGoogle, targetID: readTargetID, defaults: defaults)
        guard engineEnabled, needsEngine,
              let engineTarget = readTargetID ?? (worksOnlyInGoogle ? Self.googleTargetID : nil)
        else { return }
        let config = EngineConfig(
            sourceIDs: activeSourceIDs,
            sourceKeys: sourceKeys,
            removedSourceIDs: book.removedKeys,
            visibleSourceIDs: Array(book.visibleSourceIDs(sourceStates, calendars: localCalendars, targetID: targetID)),
            targetID: engineTarget,
            blockTitle: blockTitle,
            days: Self.daysAhead,
            skipAllDay: skipAllDay,
            skipFree: skipFree,
            skipDeclined: skipDeclined,
            // While blocks wait for a yes, an account alone still shows its meetings.
            writes: writesBlocks && (worksOnlyInGoogle || !blocksWait),
            remoteWrites: !blocksWait
                && (worksOnlyInGoogle ? GoogleBlockWrites.enabledWithoutDevice : GoogleBlockWrites.enabled),
            onlyRemote: worksOnlyInGoogle,
            schedulerIdentifier: "de.ahodge.holds.phone.sync"
        )
        let newEngine = SyncEngine(bridge: bridge, config: config)
        // Deletions a background pass saw once wait for the next one (build G).
        newEngine.waitingDeleteNonces = Set(defaults.stringArray(forKey: Keys.waitingDeletes) ?? [])
        // Build G1, for the measurements: every pass that changed something,
        // on screen or in the background, goes into the background log too.
        newEngine.onLog = { [weak self] entry in
            self?.noteEngine(entry.text)
        }
        // The work calendar goes through the Google sign-in when it shows the
        // same calendar as this device; otherwise through the device, as before.
        googleBlocks = []
        if google.isAvailable { newEngine.remote = google }
        newEngine.onRemoteBlocks = { [weak self] blocks in
            self?.googleBlocks = blocks
            self?.dayStore.reloadAll()
        }
        google.onMeetings = { [weak self] in
            guard let self else { return }
            dayStore.places.set(google.meetings?.freshPlaces() ?? [])
            dayStore.reloadAll()
            publishWidget()
            if blocksWait { preparePreview() }
        }
        newEngine.start()
        if blocksWait { preparePreview() }
        if isPaused { newEngine.setPaused(true) }
        engine = newEngine
    }

    private func stopEngine() {
        engine?.stop()
        engine = nil
    }
}

private extension String {
    /// "blocked 1 new plan" → "Blocked 1 new plan"; numbers stay as they are.
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
