import Foundation

/// What the My day widget shows (stage 5, build 5B). The iPhone app writes it
/// into the shared App Group after calendar changes and passes; the widget
/// only reads it. Today and tomorrow, so the widget turns over at midnight
/// without the app.
public struct WidgetSnapshot: Codable, Equatable, Sendable {

    /// A row's state, as My day draws it.
    public enum Status: String, Codable, Sendable {
        /// A personal plan colleagues see as a block.
        case blocked
        /// A personal plan still waiting for its block.
        case pending
        /// A personal plan left unblocked on purpose by a skip rule.
        case notBlocked
        /// A personal plan on a device without a work calendar.
        case plan
        /// A work meeting.
        case work
        /// A reminder with a time (build 5E): a moment, never blocked.
        case reminder
    }

    public struct Item: Codable, Equatable, Sendable {
        public let title: String
        public let start: Date
        public let end: Date
        public let isAllDay: Bool
        public let status: Status
        /// Where the app finds the event to open its details.
        public let calendarID: String?
        public let eventID: String?
        public let occurrenceStart: Date?
        /// A reminder's own id, so the widget can tick it off (build 6K).
        /// Snapshots written before 6K have none.
        public let reminderID: String?

        public init(title: String, start: Date, end: Date, isAllDay: Bool, status: Status,
                    ref: EventRef? = nil, reminderID: String? = nil) {
            self.reminderID = reminderID
            self.title = title
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
            self.status = status
            self.calendarID = ref?.calendarID
            self.eventID = ref?.eventID
            self.occurrenceStart = ref?.occurrenceStart
        }

        public var ref: EventRef? {
            guard let calendarID, let eventID, let occurrenceStart else { return nil }
            return EventRef(calendarID: calendarID, eventID: eventID, occurrenceStart: occurrenceStart)
        }

        public var isPersonal: Bool { status != .work && status != .reminder }

        /// Over by now.
        public func isPast(at now: Date) -> Bool { end <= now }

        /// Started and not over yet.
        public func isGoingOn(at now: Date) -> Bool { start <= now && end > now }
    }

    /// "2 plans blocked at work · 1 not blocked yet · 3 meetings", as numbers.
    public struct Summary: Equatable, Sendable {
        public let blocked: Int
        public let pending: Int
        public let meetings: Int
        /// Plans without a state: this device has no work calendar.
        public var plans = 0
    }

    public let madeAt: Date
    public let items: [Item]

    /// Without a new snapshot for this long, the widget says so instead of
    /// its summary line (decision 2026-11-27).
    public static let staleAfter: TimeInterval = 6 * 3600

    /// WidgetKit wants entries about 5 minutes apart at least ("Keeping a
    /// widget up to date"); closer moments are folded into the earlier one.
    public static let minimumEntryGap: TimeInterval = 5 * 60

    /// From this hour the quiet line speaks of the evening (decision 2026-11-27).
    public static let eveningHour = 17

    /// What the widget says once nothing is on or still to come today
    /// (decision 2026-11-27, in place of "No more plans today").
    public struct Quiet: Equatable, Sendable {
        public enum Mood: Equatable, Sendable {
            /// The day's plans are over and it is still daytime: "Time to chill".
            case chill
            /// From 17:00: "Evening's all yours".
            case evening
            /// Nothing timed today at all, before 17:00: "A free day".
            case freeDay
        }

        public let mood: Mood
        /// Today had timed rows, all of them over now.
        public let hadRows: Bool
        /// Tomorrow's first timed row, if there is one.
        public let tomorrow: Item?
    }

    public init(madeAt: Date, items: [Item]) {
        self.madeAt = madeAt
        self.items = items
    }

    /// From the merged rows of My day, the same ones the app shows, and the
    /// reminders with a time when they are switched on (build 5E). A
    /// reminder is a moment: it starts and ends at its time.
    public init(madeAt: Date, dayItems: [DayItem], reminders: [ReminderItem] = []) {
        let items = dayItems.map { row -> Item in
            let status: Status
            switch row.kind {
            case .work: status = .work
            case .personal(.blocked): status = .blocked
            case .personal(.pending): status = .pending
            case .personal(.notBlocked): status = .notBlocked
            case .personal(.plain): status = .plan
            }
            return Item(title: row.title, start: row.interval.start, end: row.interval.end,
                        isAllDay: row.isAllDay, status: status, ref: row.ref)
        }
        let moments = reminders.map {
            Item(title: $0.title, start: $0.due, end: $0.due, isAllDay: false, status: .reminder, reminderID: $0.id)
        }
        self.init(madeAt: madeAt, items: items + moments)
    }

    public func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(madeAt) >= Self.staleAfter
    }

    /// The day's rows: all-day ones first, then by start.
    public func items(on day: Date, calendar: Calendar = .current) -> [Item] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return items
            .filter { $0.end > start && $0.start < end }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.start != b.start { return a.start < b.start }
                return a.title < b.title
            }
    }

    /// The day's all-day events, for the row of chips under its heading
    /// (mockup S10nStripViews). That row takes the place of one row line.
    public func allDay(on day: Date, calendar: Calendar = .current) -> [Item] {
        items(on: day, calendar: calendar).filter(\.isAllDay)
    }

    /// Today's timed rows still going on or still to come, in order.
    public func upcoming(at now: Date, calendar: Calendar = .current) -> [Item] {
        items(on: now, calendar: calendar).filter { !$0.isAllDay && $0.end > now }
    }

    /// The next row to start today; what Small and the Lock Screen show.
    /// One already going on is not "next".
    public func next(at now: Date, calendar: Calendar = .current) -> Item? {
        upcoming(at: now, calendar: calendar).first { $0.start > now }
    }

    /// The row after `next`, for the third line on the Lock Screen.
    public func afterNext(at now: Date, calendar: Calendar = .current) -> Item? {
        let later = upcoming(at: now, calendar: calendar).filter { $0.start > now }
        return later.count > 1 ? later[1] : nil
    }

    /// The row going on right now, if any; the Lock Screen shows it as "Now".
    public func goingOn(at now: Date, calendar: Calendar = .current) -> Item? {
        upcoming(at: now, calendar: calendar).first { $0.isGoingOn(at: now) }
    }

    /// nil while something is on or still to come today.
    public func quiet(at now: Date, calendar: Calendar = .current) -> Quiet? {
        guard upcoming(at: now, calendar: calendar).isEmpty else { return nil }
        let hadRows = items(on: now, calendar: calendar).contains { !$0.isAllDay }
        let mood: Quiet.Mood
        if calendar.component(.hour, from: now) >= Self.eveningHour {
            mood = .evening
        } else {
            mood = hadRows ? .chill : .freeDay
        }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            .flatMap { day in items(on: day, calendar: calendar).first { !$0.isAllDay && $0.start >= day } }
        return Quiet(mood: mood, hadRows: hadRows, tomorrow: tomorrow)
    }

    /// "2 more today" under the next row in Small.
    public func moreAfterNext(at now: Date, calendar: Calendar = .current) -> Int {
        max(0, upcoming(at: now, calendar: calendar).filter { $0.start > now }.count - 1)
    }

    /// The rows after `next` (build 6B). Small uses `smallRows` since 6E.
    public func rest(at now: Date, calendar: Calendar = .current) -> [Item] {
        Array(upcoming(at: now, calendar: calendar).filter { $0.start > now }.dropFirst())
    }

    /// What Small shows (build 6E, mockup S6eWidgetSmall, variant A, Anton
    /// 2026-11-28 16:26): the next rows to start today, at most `limit`, and
    /// the ones left over for the "+2 more, until 22:00" line. Two things or
    /// fewer are all shown and nothing is hidden.
    public struct SmallRows: Equatable, Sendable {
        public let shown: [Item]
        public let hidden: [Item]

        /// When the hidden rows are over: the latest end among them, not the
        /// end of the last one, since a long plan can outlast later rows.
        public var hiddenUntil: Date? { hidden.map(\.end).max() }
    }

    /// Two rows fit in Small under the date (build 6E).
    public static let smallRowLimit = 2

    /// Build 6M (Anton 2026-11-29 15:08, mockup S10bNowTime): today's rows
    /// for Small, Medium and Large. A plan or meeting going on now comes
    /// first and stays until it ends, as on the Lock Screen; until then
    /// Small hid it from its start (Sport 14:30 to 16:30 gone at 15:01).
    /// A reminder is a moment and is never "now".
    public func todayRows(at now: Date, calendar: Calendar = .current) -> [Item] {
        let rows = upcoming(at: now, calendar: calendar)
        let on = rows.filter { $0.status != .reminder && $0.isGoingOn(at: now) }
        return on + rows.filter { $0.start > now }
    }

    /// What is going on now first, then what comes next (build 6M).
    public func smallRows(at now: Date, limit: Int = smallRowLimit,
                          calendar: Calendar = .current) -> SmallRows {
        let coming = todayRows(at: now, calendar: calendar)
        let shown = Array(coming.prefix(max(1, limit)))
        return SmallRows(shown: shown, hidden: Array(coming.dropFirst(shown.count)))
    }

    /// Tomorrow by the same rule, for Medium's right column (build 6Zh, mockup
    /// S6fWidgetMedium, variant A, Anton 2026-11-28 16:41): timed rows that
    /// start tomorrow, at most `limit`, the rest hidden. All-day rows are
    /// left out, as today; a row that began today is today's.
    public func tomorrowRows(at now: Date, limit: Int = smallRowLimit,
                             calendar: Calendar = .current) -> SmallRows {
        guard let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
            return SmallRows(shown: [], hidden: [])
        }
        let rows = items(on: day, calendar: calendar).filter { !$0.isAllDay && $0.start >= day }
        let shown = Array(rows.prefix(max(1, limit)))
        return SmallRows(shown: shown, hidden: Array(rows.dropFirst(shown.count)))
    }

    /// Large (build 6L, mockup S6lOnbWidget, variant A, Anton 2026-11-29
    /// 12:05): today on top and tomorrow from the middle, three lines in each
    /// half. Three rows or fewer are all shown; with more, two rows and the
    /// "+N more, until …" line take the three lines.
    public static let largeLineLimit = 3

    /// Rows that fit `lines` lines, the hidden line counted as one.
    public static func fit(_ rows: [Item], lines: Int) -> SmallRows {
        let keep = rows.count <= lines ? rows.count : max(1, lines - 1)
        return SmallRows(shown: Array(rows.prefix(keep)), hidden: Array(rows.dropFirst(keep)))
    }

    /// Build 6O (mockup S6nLargeTomorrow v2, Anton 2026-11-30 10:18 and
    /// 10:30): Large has six row lines; tomorrow's heading takes the room of
    /// a seventh. Today comes first and takes the lines it needs, never fewer
    /// than three, so tomorrow never starts above the middle. Tomorrow gets
    /// the lines left over; with none left it isn't shown. With one line left
    /// it shows its first row alone, without the "+N more" line.
    public static let largeTotalLines = 6

    public struct LargeSplit: Equatable, Sendable {
        public let today: SmallRows
        /// Lines today keeps, 3 to 6, its chip row counted.
        public let todayLines: Int
        /// nil: no room for tomorrow. Empty: tomorrow is free.
        public let tomorrow: SmallRows?
        /// Today's and tomorrow's all-day chips have a line of their own.
        public var todayChips = false
        public var tomorrowChips = false
    }

    /// The chip row counts as a line. Tomorrow gets its chips only with a
    /// row line left under them; with one line left, its first row alone.
    public func largeSplit(at now: Date, calendar: Calendar = .current) -> LargeSplit {
        let coming = todayRows(at: now, calendar: calendar)
        let todayChips = !allDay(on: now, calendar: calendar).isEmpty
        let chipLine = todayChips ? 1 : 0
        let lines = min(max(coming.count + chipLine, Self.largeLineLimit), Self.largeTotalLines)
        let today = Self.fit(coming, lines: lines - chipLine)
        let left = Self.largeTotalLines - lines
        guard left > 0 else {
            return LargeSplit(today: today, todayLines: lines, tomorrow: nil, todayChips: todayChips)
        }
        let all = tomorrowRows(at: now, limit: .max, calendar: calendar).shown
        let tomorrowDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        let tomorrowChips = left >= 2 && !(tomorrowDay.map { allDay(on: $0, calendar: calendar) } ?? []).isEmpty
        let rowLines = left - (tomorrowChips ? 1 : 0)
        let tomorrow = rowLines == 1 ? SmallRows(shown: Array(all.prefix(1)), hidden: []) : Self.fit(all, lines: rowLines)
        return LargeSplit(today: today, todayLines: lines, tomorrow: tomorrow,
                          todayChips: todayChips, tomorrowChips: tomorrowChips)
    }

    /// Large's top part: what is on now and what still starts today.
    public func largeTodayRows(at now: Date, calendar: Calendar = .current) -> SmallRows {
        largeSplit(at: now, calendar: calendar).today
    }

    /// Large's bottom part: tomorrow in the room today leaves; empty when none.
    public func largeTomorrowRows(at now: Date, calendar: Calendar = .current) -> SmallRows {
        largeSplit(at: now, calendar: calendar).tomorrow ?? SmallRows(shown: [], hidden: [])
    }

    /// "+2 more, until 22:00" (build 6E); `until` is the time as the widget
    /// writes it. Replaces "2 more things planned" from 6B.
    public static func hiddenLine(_ count: Int, until: String) -> String {
        "+\(count) more, until \(until)"
    }

    /// Counted as in My day: a past plan without its block no longer waits
    /// for one, and all-day work events are not meetings.
    public func summary(on day: Date, now: Date, calendar: Calendar = .current) -> Summary {
        let rows = items(on: day, calendar: calendar)
        return Summary(
            blocked: rows.filter { $0.status == .blocked }.count,
            pending: rows.filter { $0.status == .pending && !$0.isPast(at: now) }.count,
            meetings: rows.filter { $0.status == .work && !$0.isAllDay }.count,
            plans: rows.filter { $0.status == .plan }.count
        )
    }

    /// When the widget must redraw on its own: now, every start and end still
    /// to come today and tomorrow, the next midnight, and 17:00, when the
    /// quiet line turns to the evening.
    public func entryDates(from now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today),
              let horizon = calendar.date(byAdding: .day, value: 2, to: today)
        else { return [now] }

        var moments: Set<Date> = [tomorrow]
        for day in [today, tomorrow] {
            if let evening = calendar.date(bySettingHour: Self.eveningHour, minute: 0, second: 0, of: day), evening > now {
                moments.insert(evening)
            }
        }
        for item in items where !item.isAllDay {
            for moment in [item.start, item.end] where moment > now && moment < horizon {
                moments.insert(moment)
            }
        }

        var dates = [now]
        for moment in moments.sorted() where moment.timeIntervalSince(dates[dates.count - 1]) >= Self.minimumEntryGap {
            dates.append(moment)
        }
        return dates
    }
}

/// What the widget needs to read the day by itself (build 6K): which
/// calendars are the person's, which is the work one, and the rules My day
/// folds a plan and its block by. The app keeps its settings; this is a copy
/// for the widget, in the App Group.
public struct WidgetSetup: Codable, Equatable, Sendable {
    public var sourceIDs: [String]
    /// Calendar id to the key of its source, as the blocks' markers carry it.
    public var keys: [String: String]
    /// The keys of `sourceIDs`: whose blocks count as this person's.
    public var visibleKeys: [String]
    /// nil: this device has the work calendar only through the sign-in, and
    /// the widget knows its meetings from what the app leaves; or it has none
    /// at all (`hasWorkCalendar`).
    public var targetID: String?
    /// Missing in a setup an older Holds left: it wrote one only with a work
    /// calendar.
    private var noWorkCalendar: Bool?
    public var hasWorkCalendar: Bool { noWorkCalendar != true }
    public var blockTitle: String
    public var skipAllDay: Bool
    public var skipFree: Bool
    public var skipDeclined: Bool
    public var showReminders: Bool

    public init(sourceIDs: [String], keys: [String: String], visibleKeys: [String], targetID: String?,
                hasWorkCalendar: Bool = true, blockTitle: String, skipAllDay: Bool, skipFree: Bool, skipDeclined: Bool, showReminders: Bool) {
        self.sourceIDs = sourceIDs
        self.keys = keys
        self.visibleKeys = visibleKeys
        self.targetID = targetID
        self.noWorkCalendar = hasWorkCalendar ? nil : true
        self.blockTitle = blockTitle
        self.skipAllDay = skipAllDay
        self.skipFree = skipFree
        self.skipDeclined = skipDeclined
        self.showReminders = showReminders
    }

    /// The same settings the app builds My day with.
    public func settings(from: Date, to: Date) -> SyncSettings {
        SyncSettings(blockTitle: blockTitle, visibleSourceIDs: Set(visibleKeys), windowStart: from, windowEnd: to,
                     skipAllDay: skipAllDay, skipFree: skipFree, skipDeclined: skipDeclined)
    }
}

/// The snapshot file and the widget's own notes, in the App Group both the
/// app and the widget can reach.
public enum WidgetSnapshotStore {
    public static let appGroup = "group.de.ahodge.holds"
    static let fileName = "widget-snapshot.json"
    static let meetingsFileName = "google-meetings.json"
    static let notesKey = "widgetNotes"
    static let setupKey = "widgetSetup.v1"
    static let refreshTurnKey = "widgetRefreshTurn"
    static let refreshAtKey = "widgetRefreshAt"

    /// Build 6K.1: a tap on the widget's arrow. Counted, so each tap turns
    /// the arrow once more, and timed, so the tick shows only right after.
    public static func noteRefreshTap(at date: Date = Date()) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        defaults.set(defaults.integer(forKey: refreshTurnKey) + 1, forKey: refreshTurnKey)
        defaults.set(date.timeIntervalSinceReferenceDate, forKey: refreshAtKey)
    }

    /// How many taps so far, and when the last one came.
    public static func refreshTap() -> (turn: Int, at: Date?) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return (0, nil) }
        let seconds = defaults.double(forKey: refreshAtKey)
        return (defaults.integer(forKey: refreshTurnKey),
                seconds > 0 ? Date(timeIntervalSinceReferenceDate: seconds) : nil)
    }

    /// Build 6K: written by the app whenever it publishes the day; only when
    /// something changed.
    public static func saveSetup(_ setup: WidgetSetup) {
        guard let defaults = UserDefaults(suiteName: appGroup), loadSetup() != setup,
              let data = try? JSONEncoder().encode(setup) else { return }
        defaults.set(data, forKey: setupKey)
    }

    public static func loadSetup() -> WidgetSetup? {
        guard let defaults = UserDefaults(suiteName: appGroup), let data = defaults.data(forKey: setupKey) else {
            return nil
        }
        return try? JSONDecoder().decode(WidgetSetup.self, from: data)
    }

    public static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(fileName)
    }

    public static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    @discardableResult
    public static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot) else { return false }
        #if os(iOS)
        // Readable once the iPhone has been unlocked after a restart, so the
        // widget and the Lock Screen can show it while the phone is locked.
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        do {
            try data.write(to: url, options: options)
            return true
        } catch {
            return false
        }
    }

    /// Google's meetings for the widget. nil removes them: signed out, or
    /// Google shows another calendar. Written only on a change.
    public static func saveMeetings(_ meetings: StoredMeetings?) {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(meetingsFileName) else { return }
        guard let meetings else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard loadMeetings() != meetings, let data = try? JSONEncoder().encode(meetings) else { return }
        #if os(iOS)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        try? data.write(to: url, options: options)
    }

    public static func loadMeetings() -> StoredMeetings? {
        guard let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent(meetingsFileName),
            let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StoredMeetings.self, from: data)
    }

    /// A line from the widget for the app's background log (build 5B: can the
    /// widget read the calendars itself?). The newest 20 are kept.
    public static func noteFromWidget(_ text: String, at date: Date = Date()) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        var notes = defaults.stringArray(forKey: notesKey) ?? []
        notes.append("\(date.timeIntervalSinceReferenceDate)|\(text)")
        if notes.count > 20 { notes.removeFirst(notes.count - 20) }
        defaults.set(notes, forKey: notesKey)
    }

    /// The widget's notes, oldest first, and forgets them.
    public static func takeWidgetNotes() -> [(date: Date, text: String)] {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return [] }
        let notes = defaults.stringArray(forKey: notesKey) ?? []
        defaults.removeObject(forKey: notesKey)
        return notes.compactMap { line in
            guard let bar = line.firstIndex(of: "|"),
                  let seconds = Double(line[..<bar])
            else { return nil }
            return (Date(timeIntervalSinceReferenceDate: seconds), String(line[line.index(after: bar)...]))
        }
    }
}

/// The links a widget tap opens Holds with.
public enum WidgetLink {
    public static let scheme = "holds"

    public enum Destination: Equatable, Sendable {
        /// The app on My day.
        case myDay
        /// The New plan editor ("+").
        case newPlan
        /// One event's details.
        case event(EventRef)
    }

    public static func url(_ destination: Destination) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        switch destination {
        case .myDay:
            parts.host = "myday"
        case .newPlan:
            parts.host = "new"
        case .event(let ref):
            parts.host = "event"
            parts.queryItems = [
                URLQueryItem(name: "calendar", value: ref.calendarID),
                URLQueryItem(name: "event", value: ref.eventID),
                // Seconds since 2001, the way Date keeps them, so the start
                // comes back to the same instant.
                URLQueryItem(name: "start", value: String(ref.occurrenceStart.timeIntervalSinceReferenceDate)),
            ]
        }
        return parts.url ?? URL(string: "\(scheme)://myday")!
    }

    public static func destination(of url: URL) -> Destination? {
        guard url.scheme == scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        switch parts.host {
        case "myday":
            return .myDay
        case "new":
            return .newPlan
        case "event":
            let query = parts.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            guard let calendarID = value("calendar"), let eventID = value("event"),
                  let seconds = value("start").flatMap(Double.init)
            else { return nil }
            return .event(EventRef(calendarID: calendarID, eventID: eventID,
                                   occurrenceStart: Date(timeIntervalSinceReferenceDate: seconds)))
        default:
            return nil
        }
    }
}
