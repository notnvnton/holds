import AppIntents
import CalendarBridge
import EventKit
import HoldsUI
import SwiftUI
import SyncCore
import WidgetKit

// The My day widget (stage 5, build 5B), drawn after the mockup
// "iPhone v2 · My day widget (draft)", approved 2026-11-27: Small, Medium,
// Large, and the Lock Screen line and rectangle. It draws the snapshot the
// app writes; times move on through the timeline, without the app.
// Build 5D, variants 7–10 of the same mockup: the Lock Screen rectangle
// without its grey box, and a quiet line with an emoji once the day is done.
// Build 6B, mockup "iPhone v2 · Widget, bigger date and kinds" (variant 6,
// approved 2026-11-28): the date as on the app icon in Small, Medium and
// Large, smaller names, a row for the rest of the day, and reminders drawn
// apart from plans and meetings. The Lock Screen is unchanged.
// Build 6E, mockup S6eWidgetSmall (variant A, approved 2026-11-28 16:26):
// Small shows up to two rows, then "+N more, until 22:00".
// Build 6Zh, mockup S6fWidgetMedium (variant A, approved 2026-11-28 16:41):
// Medium shows today on the left, as Small does, and tomorrow on the right.

struct MyDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MyDay", provider: MyDayProvider()) { entry in
            MyDayView(entry: entry)
        }
        .configurationDisplayName("My day")
        .description("Your day at a glance, no doubles.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: Timeline

nonisolated struct DayEntry: TimelineEntry {
    let date: Date
    /// nil until Holds has written its first snapshot.
    let snapshot: WidgetSnapshot?
    /// Build 6K.1: how the arrow by the date looks in this entry.
    var refresh = RefreshState()
    /// Where the person works, from the app's last Google read while fresh.
    var places: [WorkPlace] = []
}

/// Build 6K.1 (Anton 2026-11-29 12:58): after a tap on the arrow, the next
/// entry turns it once and it becomes the lavender tick; an entry a moment
/// later turns it back into the arrow. Widgets animate only between entries,
/// at most two seconds (Apple, "Animating data updates in widgets and Live
/// Activities"), so the turn plays when the fresh day arrives, not while it
/// is read.
nonisolated struct RefreshState: Equatable {
    /// Taps so far; each one adds a full turn.
    var turn = 0
    /// Show the tick in place of the arrow.
    var done = false
}

nonisolated private struct RefreshStateKey: EnvironmentKey {
    static let defaultValue = RefreshState()
}

extension EnvironmentValues {
    nonisolated var refreshState: RefreshState {
        get { self[RefreshStateKey.self] }
        set { self[RefreshStateKey.self] = newValue }
    }
}

nonisolated struct MyDayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry {
        DayEntry(date: Date(), snapshot: .sample(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        let now = Date()
        let stored = WidgetSnapshotStore.load()
        completion(DayEntry(date: now, snapshot: stored ?? (context.isPreview ? .sample(now: now) : nil),
                            places: Self.places(at: now)))
    }

    /// The working locations the app left with Google's meetings. Like the
    /// meetings, only while that read is fresh: the device has none of its own.
    static func places(at now: Date) -> [WorkPlace] {
        WidgetSnapshotStore.loadMeetings()?.read.freshPlaces(now: now) ?? []
    }

    /// Build 6K: how soon the widget asks to be read again. iOS decides when
    /// it really happens (a budget of roughly 40 to 70 reloads a day for a
    /// widget people look at, Apple, "Keeping a widget up to date").
    static let refreshAfter: TimeInterval = 15 * 60
    /// Build 6K.1: how long after the tap the lavender tick stays.
    static let tickShown: TimeInterval = 2.5

    /// An entry for every start and end still to come, so "Now" and "Next"
    /// move on by themselves. Build 6K: the widget first reads today and
    /// tomorrow itself, so a change in Calendar or Reminders shows up without
    /// opening Holds, and asks again in 15 minutes. Until 6K it showed only
    /// the app's snapshot and asked again after six hours. The app's snapshot
    /// stays the fallback when the widget can't read (a locked iPhone after a
    /// restart, no access, nothing set up yet).
    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        Task {
            let now = Date()
            let kept = WidgetSnapshotStore.load()
            var snapshot = kept
            if let fresh = await WidgetReader.read(now: now, kept: kept) {
                WidgetSnapshotStore.save(fresh)
                snapshot = fresh
            }
            let next = now.addingTimeInterval(Self.refreshAfter)
            guard let snapshot else {
                completion(Timeline(entries: [DayEntry(date: now, snapshot: nil)], policy: .after(next)))
                return
            }
            // Build 6K.1: right after a tap on the arrow, the tick first, then
            // the arrow again a moment later. Both reloads that follow a tap
            // (the system may ask twice) draw the same.
            let tap = WidgetSnapshotStore.refreshTap()
            let tickUntil = tap.at.map { $0.addingTimeInterval(Self.tickShown) }
            let places = Self.places(at: now)
            var entries = snapshot.entryDates(from: now).map {
                DayEntry(date: $0, snapshot: snapshot, refresh: RefreshState(turn: tap.turn), places: places)
            }
            if let tickUntil, tickUntil > now, !entries.isEmpty {
                entries[0].refresh.done = true
                entries.append(DayEntry(date: tickUntil, snapshot: snapshot, refresh: RefreshState(turn: tap.turn),
                                        places: places))
                entries.sort { $0.date < $1.date }
            }
            completion(Timeline(entries: entries, policy: .after(next)))
        }
    }
}

/// Build 6K: the widget reads the day by itself, the way the app does it
/// (`CalendarBridge.snapshot`, then `DayModel` folds each plan and its block
/// into one row), with the setup the app leaves in the App Group. One line
/// per read goes into the app's background log, so the first run also
/// answers whether the widget may read reminders on its own.
enum WidgetReader {
    nonisolated static func read(now: Date, kept: WidgetSnapshot?) async -> WidgetSnapshot? {
        guard let setup = WidgetSnapshotStore.loadSetup(), !setup.sourceIDs.isEmpty || setup.targetID != nil else {
            WidgetSnapshotStore.noteFromWidget("Widget read skipped: no setup from the app yet", at: now)
            return nil
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            WidgetSnapshotStore.noteFromWidget(
                "Widget read skipped: calendar access \(name(of: EKEventStore.authorizationStatus(for: .event)))", at: now)
            return nil
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 2, to: today) else { return nil }
        let bridge = CalendarBridge()
        guard let read = try? bridge.snapshot(sourceIDs: setup.sourceIDs, keys: setup.keys,
                                              targetID: setup.targetID, from: today, to: end)
        else {
            WidgetSnapshotStore.noteFromWidget("Widget read failed: a calendar is missing; kept the app's day", at: now)
            return nil
        }
        // Google's meetings the app left, while fresh: the same day as in the app.
        let google = WidgetSnapshotStore.loadMeetings()?.read
        let target = WorkMeetings.merge(device: read.target, google: google, now: now)
        let withGoogle = google.map { now.timeIntervalSince($0.readAt) <= WorkMeetings.maxAge } ?? false
        let items = DayModel.items(sources: read.sources, target: target,
                                   settings: setup.settings(from: today, to: end), from: today, to: end,
                                   extraBlocks: setup.targetID == nil ? WorkMeetings.blockIntervals(google, now: now) : [],
                                   hasWorkCalendar: setup.hasWorkCalendar)
        // An empty answer is not "no events": the system can lose calendars
        // for a moment. The app's day stays while it still has rows to come.
        if items.isEmpty, let kept, kept.items.contains(where: { $0.status != .reminder && $0.end > now }) {
            WidgetSnapshotStore.noteFromWidget("Widget read 0 events; kept the app's day", at: now)
            return nil
        }
        // nil: reminders on, but the widget can't read them; it keeps the
        // ones it has.
        var reminders: [ReminderItem]? = []
        let reminderAccess = EKEventStore.authorizationStatus(for: .reminder)
        if setup.showReminders {
            reminders = reminderAccess == .fullAccess ? await bridge.reminders(from: today, to: end) : nil
        }
        var snapshot = WidgetSnapshot(madeAt: now, dayItems: items, reminders: reminders ?? [])
        if reminders == nil, let kept {
            snapshot = WidgetSnapshot(madeAt: now, items: snapshot.items + kept.items.filter { $0.status == .reminder })
        }
        let reminderPart: String
        if !setup.showReminders {
            reminderPart = "reminders off"
        } else if let reminders {
            reminderPart = "\(reminders.count) reminders"
        } else {
            reminderPart = "reminders not readable (access \(name(of: reminderAccess))), kept \(kept?.items.filter { $0.status == .reminder }.count ?? 0)"
        }
        WidgetSnapshotStore.noteFromWidget(
            "Widget read the day itself: \(items.count) events\(withGoogle ? " with Google's meetings" : ""), \(reminderPart)", at: now)
        return snapshot
    }

    nonisolated private static func name(of status: EKAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not asked"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .fullAccess: return "full"
        case .writeOnly: return "add only"
        default: return "other (\(status.rawValue))"
        }
    }
}

extension WidgetSnapshot {
    /// The mockup's day, for the widget gallery before Holds has written anything.
    nonisolated static func sample(now: Date) -> WidgetSnapshot {
        let day = Calendar.current.startOfDay(for: now)
        func at(_ hours: Double) -> Date { day.addingTimeInterval(hours * 3600) }
        return WidgetSnapshot(madeAt: now, items: [
            Item(title: "Weekly sync", start: at(9.5), end: at(10), isAllDay: false, status: .work),
            Item(title: "Sport", start: at(12.5), end: at(14.5), isAllDay: false, status: .blocked),
            Item(title: "Dentist", start: at(15), end: at(16), isAllDay: false, status: .blocked),
            Item(title: "Campaign review", start: at(17), end: at(18), isAllDay: false, status: .work),
            Item(title: "Bouldering", start: at(19), end: at(20), isAllDay: false, status: .pending),
            Item(title: "Water the plants", start: at(34), end: at(34), isAllDay: false, status: .reminder),
            Item(title: "Sport", start: at(37), end: at(39), isAllDay: false, status: .blocked),
        ])
    }
}

// MARK: Look, from the mockup

/// Build 6D.1 (Anton 2026-11-28 13:38): the widget follows the iPhone's
/// appearance too, with the light colours of the app's light theme. The
/// Lock Screen keeps the dark ones: iOS draws it in one colour from how
/// light each colour is, and dark ink would fade there.
private enum Ink {
    static let primary = HoldsPalette.adaptive(dark: .white, light: HoldsPalette.rgb(28, 28, 30))
    static let accent = HoldsPalette.adaptive(dark: HoldsPalette.rgb(143, 211, 196), light: HoldsPalette.rgb(47, 111, 99))
    static let secondary = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.62), light: HoldsPalette.rgb(60, 60, 67, 0.72))
    static let lock = HoldsPalette.adaptive(dark: HoldsPalette.rgb(156, 207, 196), light: HoldsPalette.rgb(39, 110, 97))
    static let blockedBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175), light: HoldsPalette.rgb(94, 156, 145))
    static let pendingBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175, 0.78), light: HoldsPalette.rgb(94, 156, 145, 0.8))
    static let workBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(140, 159, 214), light: HoldsPalette.rgb(115, 136, 196))
    static let mutedBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(150, 150, 158), light: HoldsPalette.rgb(130, 130, 138))
    static let circle = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.75), light: HoldsPalette.rgb(60, 60, 67, 0.72))
    static let reminderFill = HoldsPalette.adaptive(dark: Color.white.opacity(0.08), light: Color.black.opacity(0.05))
    static let hairline = HoldsPalette.adaptive(dark: Color.white.opacity(0.10), light: Color.black.opacity(0.09))
    /// Build 6M: the tint under the plan going on now.
    static let nowFill = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175, 0.16), light: HoldsPalette.rgb(79, 138, 126, 0.12))
}

private enum WidgetText {
    /// "Thu, 19 Nov", as in My day.
    static func day(_ date: Date) -> String {
        "\(date.formatted(.dateTime.weekday(.abbreviated))), \(date.formatted(.dateTime.day())) \(date.formatted(.dateTime.month(.abbreviated)))"
    }

    /// The iPhone shows AM and PM: the time column needs more room.
    static var uses12Hour: Bool {
        DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
    }

    /// Large: the line My day shows, at the foot, with the reminders (build 6B).
    static func long(_ summary: WidgetSnapshot.Summary, reminders: Int = 0) -> String {
        var parts: [String] = []
        if summary.plans > 0 { parts.append(DayGap.plans(summary.plans)) }
        if summary.blocked > 0 { parts.append("\(summary.blocked) \(summary.blocked == 1 ? "plan" : "plans") blocked at work") }
        if summary.pending > 0 { parts.append("\(summary.pending) not blocked yet") }
        if summary.meetings > 0 { parts.append("\(summary.meetings) \(summary.meetings == 1 ? "meeting" : "meetings")") }
        if reminders > 0 { parts.append("\(reminders) \(reminders == 1 ? "reminder" : "reminders")") }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
    }

    /// Under a row's name: "Now · until 14:30" while it is on, else its time.
    static func detail(_ item: WidgetSnapshot.Item, now: Date) -> String {
        item.status != .reminder && item.isGoingOn(at: now) ? "Now · until \(ClockText.time(item.end))" : when(item)
    }

    /// "15:00 to 16:00"; a reminder is a moment, so only "11:00" (build 5E).
    static func when(_ item: WidgetSnapshot.Item) -> String {
        item.status == .reminder ? ClockText.time(item.start) : ClockText.range(item.start, item.end)
    }

    /// The quiet line's head (decision 2026-11-27). Build 6N: a no-break
    /// space ties the sign to the last word, so a head that wraps reads
    /// "Evening's all / yours 🌙", never a sign alone on its line.
    static func quietHead(_ quiet: WidgetSnapshot.Quiet) -> String {
        switch quiet.mood {
        case .chill: return "Time to chill\u{00A0}☕️"
        case .evening: return "Evening's all yours\u{00A0}🌙"
        case .freeDay: return "A free day\u{00A0}🌤️"
        }
    }

    static func quietDetail(_ quiet: WidgetSnapshot.Quiet) -> String {
        if quiet.hadRows { return "Nothing else planned today" }
        return quiet.mood == .freeDay ? "Nothing planned yet" : "Nothing planned today"
    }

    /// "Tomorrow 09:00 Gym".
    static func tomorrow(_ item: WidgetSnapshot.Item) -> String {
        "Tomorrow \(ClockText.time(item.start)) \(item.title)"
    }

    static func link(_ item: WidgetSnapshot.Item) -> URL {
        item.ref.map { WidgetLink.url(.event($0)) } ?? WidgetLink.url(.myDay)
    }
}

// MARK: The widget

struct MyDayView: View {
    let entry: DayEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    /// The Lock Screen keeps the dark colours (build 6D.1).
    private var isAccessory: Bool {
        family == .accessoryRectangular || family == .accessoryInline || family == .accessoryCircular
    }

    var body: some View {
        content
            .environment(\.colorScheme, isAccessory ? .dark : scheme)
            .environment(\.refreshState, entry.refresh)
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var content: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemMedium: MediumView(snapshot: snapshot, now: entry.date, places: entry.places)
            case .systemLarge: LargeView(snapshot: snapshot, now: entry.date, places: entry.places)
            case .accessoryRectangular: RectangularView(snapshot: snapshot, now: entry.date)
            case .accessoryInline: InlineView(snapshot: snapshot, now: entry.date)
            default: SmallView(snapshot: snapshot, now: entry.date, places: entry.places)
            }
        } else {
            NotSetUpView()
        }
    }

    @ViewBuilder private var background: some View {
        switch family {
        case .accessoryRectangular, .accessoryInline, .accessoryCircular:
            Color.clear
        default:
            // Light (build 6D.1): the app's light background.
            ZStack {
                LinearGradient(colors: scheme == .dark
                                   ? [HoldsPalette.rgb(37, 39, 44), HoldsPalette.rgb(24, 25, 29)]
                                   : [HoldsPalette.rgb(250, 250, 252), HoldsPalette.rgb(236, 238, 242)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [scheme == .dark ? HoldsPalette.rgb(111, 168, 153, 0.16)
                                                        : HoldsPalette.rgb(94, 156, 145, 0.14), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 200)
            }
        }
    }
}

/// 1 · Small (build 6B, mockup iWidget2, variant 6, approved 2026-11-28):
/// the date as on the app icon and the next rows by their kind. Build 6E
/// (mockup S6eWidgetSmall, variant A): up to two rows, as in Medium; with
/// three things or more, two rows and "+N more, until 22:00"; with one,
/// "Nothing else planned today". Build 6O: no stale line any more; the
/// arrow updates the widget (Anton 2026-11-29 23:26).
private struct SmallView: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var places: [WorkPlace] = []

    var body: some View {
        TodayColumn(snapshot: snapshot, now: now, places: places)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Ink.primary)
            .widgetURL(WidgetLink.url(.myDay))
    }
}

/// Today as Small shows it (6E). Since 6Zh also Medium's left column, where
/// rows open their events, the quiet line is smaller to fit half the width,
/// and tomorrow has its own column instead of the "Tomorrow 09:00" line.
private struct TodayColumn: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var inMedium = false
    var places: [WorkPlace] = []

    var body: some View {
        // The all-day chips take one row's place (mockup S10nStripViews).
        let chips = snapshot.allDay(on: now)
        let small = snapshot.smallRows(at: now, limit: chips.isEmpty ? WidgetSnapshot.smallRowLimit : 1)
        let on = small.shown.isEmpty ? snapshot.goingOn(at: now) : nil
        VStack(alignment: .leading, spacing: 0) {
            // Build 6K (mockup S6kWidgetTap v2, Anton 12:46): the arrow that
            // reads the day again. Small: the arrow alone (S1); Medium: a 26 pt
            // circle, level with "+" (M1). The date words shorten before they
            // would reach it. Build 6K.2 (screenshots 13:06): centred on the
            // date's row; on its bottom it hung up to 6 pt below the "29".
            HStack(alignment: .center, spacing: 4) {
                DateMark(date: now, places: WorkPlace.on(now, places))
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if inMedium {
                    RefreshButton(circle: 26)
                } else {
                    // Build 6K.3 (screenshot 13:10): the arrow's foot on the
                    // line the "29" and the weekday stand on. Centred it sat
                    // 10 px (≈3.3 pt) above that line, on the bottom 9 px below.
                    RefreshButton()
                        .offset(y: 3.3)
                }
            }
            .frame(height: 32)
            VStack(alignment: .leading, spacing: 6) {
                if !chips.isEmpty {
                    WidgetChips(items: chips, fit: 1, links: inMedium)
                }
                if !small.shown.isEmpty {
                    ShortList(rows: small, links: inMedium, now: now)
                    if small.hidden.isEmpty, small.shown.count == 1 {
                        NothingElseLine()
                    }
                } else if let on {
                    OpenRow(item: on, detail: "Now · until \(ClockText.time(on.end))", link: inMedium, isNow: true)
                    NothingElseLine()
                } else if let quiet = snapshot.quiet(at: now) {
                    QuietBlock(quiet: quiet, compact: inMedium)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            if !inMedium, small.shown.isEmpty, on == nil, let tomorrow = snapshot.quiet(at: now)?.tomorrow {
                Text(WidgetText.tomorrow(tomorrow))
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// Up to two rows and, when more is hidden, "+N more, until 22:00" (6E).
private struct ShortList: View {
    let rows: WidgetSnapshot.SmallRows
    var links = false
    /// Build 6M: today's lists pass the moment, so a plan going on reads
    /// "Now · until 16:30" (as on the Lock Screen); tomorrow's pass nil.
    var now: Date? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.shown.enumerated()), id: \.offset) { _, item in
                let on = now.map { item.status != .reminder && item.isGoingOn(at: $0) } ?? false
                OpenRow(item: item, detail: now.map { WidgetText.detail(item, now: $0) } ?? WidgetText.when(item),
                        link: links, isNow: on)
            }
            if let until = rows.hiddenUntil {
                HiddenLine(count: rows.hidden.count, until: until)
            }
        }
    }
}

/// A row that opens its event where the widget allows it: Small takes only
/// one tap for the whole widget, Medium and Large one per row.
private struct OpenRow: View {
    let item: WidgetSnapshot.Item
    let detail: String
    var link = false
    var isNow = false

    /// Build 6K: a reminder's circle ticks it off in every size; the rest
    /// of the row opens it, where the widget takes taps per row.
    var body: some View {
        WidgetRow(item: item, detail: detail, even: true, isNow: isNow,
                  link: link ? WidgetText.link(item) : nil,
                  tickID: item.status == .reminder ? item.reminderID : nil)
    }
}

private struct NothingElseLine: View {
    var body: some View {
        Text("Nothing else planned today")
            .font(.system(size: 12))
            .foregroundStyle(Ink.secondary)
            .padding(.top, 4)
    }
}

/// The date as on the app icon (Anton, 2026-11-28 01:47 and 01:51): the
/// day's number, the stroke from sage to lavender, the weekday in full. When
/// the full name doesn't fit, the short one ("Wed").
private struct DateMark: View {
    let date: Date
    var size: CGFloat = 28
    /// Where the person works today: its icon after the weekday, on the
    /// line where Medium's "Tomorrow · Wed" stands with its own, so the two
    /// icons are level. The mark keeps its height. Dropped when it won't fit.
    var places: [WorkPlace] = []

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: size, weight: .bold))
                .monospacedDigit()
                .tracking(-0.5)
                .lineLimit(1)
                .fixedSize()
            IconStroke()
                .frame(width: size * 0.5, height: size + 4)
            // Build 6I (mockup S6iWidgetDate, variant A, Anton 2026-11-28
            // 18:52): the month in small grey words over the weekday, so the
            // date is whole. Same height as before; the month line is never
            // wider than the weekday, so the width doesn't grow either.
            ViewThatFits(in: .horizontal) {
                words(.wide, .wide)
                words(.abbreviated, .wide)
                words(.abbreviated, .abbreviated)
                words(.abbreviated, .abbreviated, withPlace: false)
            }
            .frame(height: size + 4, alignment: .bottom)
        }
        .frame(height: size + 4)
    }

    private func words(_ weekday: Date.FormatStyle.Symbol.Weekday,
                       _ month: Date.FormatStyle.Symbol.Month,
                       withPlace: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date.formatted(.dateTime.month(month)))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .fixedSize()
            HStack(spacing: 4) {
                Text(date.formatted(.dateTime.weekday(weekday)))
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
                if withPlace, !places.isEmpty {
                    Text("·")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.secondary)
                    PlaceLine(places: places, day: date, iconsOnly: true, size: 12)
                        .fixedSize()
                }
            }
        }
        .padding(.bottom, 2)
    }
}

/// The icon's diagonal stroke, from sage at the bottom to lavender at the top.
private struct IconStroke: View {
    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            Path { path in
                path.move(to: CGPoint(x: w * 0.2, y: h * 0.9))
                path.addLine(to: CGPoint(x: w * 0.8, y: h * 0.1))
            }
            .stroke(
                LinearGradient(colors: [Ink.blockedBar, Ink.workBar],
                               startPoint: .bottomLeading, endPoint: .topTrailing),
                style: StrokeStyle(lineWidth: 3, lineCap: .round)
            )
        }
        .widgetAccentable()
    }
}

/// One row by its kind (Anton, 2026-11-28 01:45): a plan or a meeting has a
/// bar, as it takes time in a calendar; a reminder has a ring on a soft grey
/// chip, as in Calendar's widget, because it is a task.
private struct WidgetRow: View {
    let item: WidgetSnapshot.Item
    let detail: String
    var titleSize: CGFloat = 13
    var detailSize: CGFloat = 11.5
    /// A plan or meeting as tall as a reminder, its name at the same height
    /// (6Zh.1, Anton 16:48: tomorrow's rows sat higher than today's). A
    /// reminder's name sits 3 pt into its box; without this a plan's name
    /// starts at the top. Small, Medium and, since 6L, Large.
    /// Build 6L: one fixed height for both kinds. A reminder's row could be
    /// squeezed in a tight widget (its time shrinks to 0.85), a plan's could
    /// not, so the columns of Medium drifted apart row by row. With the same
    /// head, gap and row height, today's and tomorrow's rows stand in pairs.
    var even = false
    /// Build 6M (mockup S10bNowTime): the plan going on now, on a soft tint,
    /// "Now" in the accent colour.
    var isNow = false
    /// Build 6K: the row opens this (Medium, Large); a reminder's circle
    /// stays out of the link, so a tap on it ticks the reminder instead.
    var link: URL? = nil
    /// Build 6K: the reminder's id; its circle becomes a button that marks
    /// it done in Reminders (`WidgetTickReminderIntent`).
    var tickID: String? = nil

    /// 13 pt name + 1 + 11.5 pt time ≈ 30.2 pt, with 3 pt above and below.
    static let evenHeight: CGFloat = 36

    var body: some View {
        if item.status == .reminder {
            HStack(spacing: 7) {
                tickMark
                linked(text)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(height: even ? Self.evenHeight : nil)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.reminderFill))
            .padding(.horizontal, -6)
        } else if even {
            linked(
                HStack(spacing: 7) {
                    StatusBar(status: item.status, width: 3)
                    text
                }
                .padding(.vertical, 3)
                .padding(.horizontal, isNow ? 6 : 0)
                .frame(height: Self.evenHeight)
                .background(RoundedRectangle(cornerRadius: 8).fill(isNow ? Ink.nowFill : Color.clear))
                .padding(.horizontal, isNow ? -6 : 0)
            )
        } else {
            HStack(spacing: 7) {
                StatusBar(status: item.status, width: 3)
                text
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func linked<Content: View>(_ content: Content) -> some View {
        if let link {
            Link(destination: link) { content }
        } else {
            content
        }
    }

    /// The circle; with an id, a button with 6 pt more to tap on every side
    /// that does not change the row's layout. While the intent runs, the
    /// system dims what it marked as invalidatable.
    @ViewBuilder private var tickMark: some View {
        let ring = Circle()
            .strokeBorder(Ink.circle, lineWidth: 1.6)
            .frame(width: 12, height: 12)
        if let tickID {
            Button(intent: WidgetTickReminderIntent(reminderID: tickID)) {
                ring
                    .padding(6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(-6)
            .invalidatableContent()
            .accessibilityLabel("Mark as done")
        } else {
            ring
        }
    }

    /// "Now" in the accent colour while the plan is on; the rest grey.
    private var detailText: Text {
        let head = "Now · "
        guard isNow, detail.hasPrefix(head) else {
            return Text(detail).foregroundColor(Ink.secondary)
        }
        return Text("Now").fontWeight(.bold).foregroundColor(Ink.accent)
            + Text(" · " + detail.dropFirst(head.count)).foregroundColor(Ink.secondary)
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(item.title)
                    .font(.system(size: titleSize, weight: .semibold))
                    .lineLimit(1)
                StatusIcon(status: item.status, size: 9)
            }
            detailText
                .font(.system(size: detailSize))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "+2 more, until 22:00" under Small's two rows (build 6E, mockup
/// S6eWidgetSmall, variant A): only when something is still hidden, and
/// until when the day is busy. Replaces 6B's "2 more things planned" with
/// its time span; still no marks for the kinds (6D.2).
private struct HiddenLine: View {
    let count: Int
    let until: Date

    var body: some View {
        Text(WidgetSnapshot.hiddenLine(count, until: ClockText.time(until)))
            .font(.system(size: 11.5, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(Ink.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }
}

/// 2 · Medium (build 6Zh, mockup S6fWidgetMedium, variant A, approved
/// 2026-11-28 16:41): today on the left, as in Small, and tomorrow on the
/// right by the same rule, "+" next to its head. Until 6Zh: the day's count
/// on the left and the next three rows on the right (6B).
private struct MediumView: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var places: [WorkPlace] = []

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            TodayColumn(snapshot: snapshot, now: now, inMedium: true, places: places)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            TomorrowColumn(snapshot: snapshot, now: now, places: places)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// "Tomorrow · Sun" with "+", level with the date mark, then tomorrow's rows;
/// a free tomorrow says so.
private struct TomorrowColumn: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var places: [WorkPlace] = []

    var body: some View {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let chips = snapshot.allDay(on: day)
        let rows = snapshot.tomorrowRows(at: now, limit: chips.isEmpty ? WidgetSnapshot.smallRowLimit : 1)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 6) {
                TomorrowHeading(day: day, places: WorkPlace.on(day, places))
                    .padding(.bottom, 2)
                Spacer(minLength: 0)
                // Build 6K.2: "+" centred in the 32 pt row, as the arrow on
                // the left is; "Tomorrow · Mon" stays on the weekday's line.
                PlusButton(size: 26)
                    .frame(height: 32)
            }
            .frame(height: 32, alignment: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                if !chips.isEmpty {
                    WidgetChips(items: chips, fit: 1, links: true)
                }
                if !rows.shown.isEmpty {
                    ShortList(rows: rows, links: true)
                } else if chips.isEmpty {
                    FreeDay(day: day)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
    }
}

/// "Tomorrow · Tue", then the icon of where the person works tomorrow, as
/// today's stands after its weekday.
private struct TomorrowHeading: View {
    let day: Date
    let places: [WorkPlace]

    var body: some View {
        HStack(spacing: 5) {
            Text("Tomorrow · \(day.formatted(.dateTime.weekday(.abbreviated)))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .fixedSize()
            if !places.isEmpty {
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.secondary)
                PlaceLine(places: places, day: day, iconsOnly: true, size: 12)
                    .fixedSize()
            }
        }
        .lineLimit(1)
    }
}

/// The day's all-day events as chips in one line, the rest as "+N"
/// (mockup S10nStripViews). In Medium and Large a chip opens its event.
private struct WidgetChips: View {
    let items: [WidgetSnapshot.Item]
    let fit: Int
    var links = false

    var body: some View {
        let shown = Array(items.prefix(fit))
        HStack(spacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                let chip = AllDayChip(title: item.title, isWork: item.status == .work, size: 11)
                if links {
                    Link(destination: WidgetText.link(item)) { chip }
                } else {
                    chip
                }
            }
            if items.count > shown.count {
                MoreChip(count: items.count - shown.count, size: 11)
            }
        }
        .lineLimit(1)
    }
}

/// 3 · Large (build 6L, mockup S6lOnbWidget, variant A, Anton 2026-11-29
/// 12:05): the date mark with "+", today on top, a hairline, then
/// "Tomorrow · Mon"; rows as in Small and Medium, the same height and gap.
/// Build 6O (mockup S6nLargeTomorrow v2, Anton 2026-11-30): today takes the
/// lines it needs, three to six; tomorrow comes up from the bottom into the
/// room left and never above the middle; a full day hides it. Until 6L: up
/// to six of today's rows, finished ones dimmed, the day's count (6B).
private struct LargeView: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var places: [WorkPlace] = []

    /// The height of `lines` rows and the gaps between them.
    private static func height(_ lines: Int) -> CGFloat {
        CGFloat(lines) * WidgetRow.evenHeight + CGFloat(max(0, lines - 1)) * 6
    }

    var body: some View {
        let split = snapshot.largeSplit(at: now)
        let today = split.today
        let on = today.shown.isEmpty ? snapshot.goingOn(at: now) : nil
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                DateMark(date: now, size: 34, places: WorkPlace.on(now, places))
                Spacer(minLength: 0)
                // Build 6K: the arrow and "+" the same size, 30 pt (Anton 12:42).
                HStack(spacing: 8) {
                    RefreshButton(circle: 30)
                    PlusButton(size: 30)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if split.todayChips {
                    WidgetChips(items: snapshot.allDay(on: now), fit: 2, links: true)
                }
                if !today.shown.isEmpty {
                    ShortList(rows: today, links: true, now: now)
                } else if let on {
                    OpenRow(item: on, detail: "Now · until \(ClockText.time(on.end))", link: true, isNow: true)
                    NothingElseLine()
                } else if let quiet = snapshot.quiet(at: now) {
                    QuietBlock(quiet: quiet)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.height(split.todayLines),
                   maxHeight: Self.height(split.todayLines), alignment: .topLeading)
            .padding(.top, 10)
            if let tomorrow = split.tomorrow {
                Group {
                    Rectangle().fill(Ink.hairline).frame(height: 0.5)
                        .padding(.top, 8)
                    TomorrowHeading(day: day, places: WorkPlace.on(day, places))
                        .padding(.top, 7)
                    VStack(alignment: .leading, spacing: 6) {
                        if split.tomorrowChips {
                            WidgetChips(items: snapshot.allDay(on: day), fit: 2, links: true)
                        }
                        if !tomorrow.shown.isEmpty {
                            ShortList(rows: tomorrow, links: true)
                        } else if !split.tomorrowChips {
                            FreeDay(day: day)
                        }
                    }
                    .padding(.top, 4)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Spacer(minLength: 0)
        }
        // Between timeline entries: tomorrow slides up as today's rows end.
        .animation(.smooth(duration: 0.8), value: split.todayLines)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// "Nothing planned · A free Monday" when tomorrow is empty (6Zh; shared
/// with Large in 6L).
private struct FreeDay: View {
    let day: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Nothing planned")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Text("A free \(day.formatted(.dateTime.weekday(.wide)))")
                .font(.system(size: 11.5))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
        }
    }
}

/// The quiet line once nothing is on or to come today: a head with an emoji
/// and what it means. On the Lock Screen iOS draws it in one colour.
private struct QuietBlock: View {
    let quiet: WidgetSnapshot.Quiet
    /// Half of Medium (6Zh): the row sizes, so it fits next to tomorrow.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 3) {
            // Build 6N (screenshot 2026-11-29 22:51): in Small the head had
            // one line and lost its end ("Evening's all your..."); it needs
            // ~150 pt at 85 %, Small gives ~133. Now two lines, as in Medium.
            Text(WidgetText.quietHead(quiet))
                .font(.system(size: compact ? 13 : 17, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Text(WidgetText.quietDetail(quiet))
                .font(.system(size: compact ? 11.5 : 13))
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 4 and 7 · Lock Screen, below the clock: three lines, no box (variant 7).
/// What and when, the name with the lock or clock right of it (Anton,
/// 2026-11-27 22:29: no "Blocked at work" line), then what comes after.
private struct RectangularView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let on = snapshot.goingOn(at: now) {
                FirstLine(text: "Now · until \(ClockText.time(on.end))")
                NameLine(text: on.title, status: on.status)
                if let next = snapshot.next(at: now) {
                    ThirdLine(text: "Then \(ClockText.time(next.start)) \(next.title)")
                }
            } else if let next = snapshot.next(at: now) {
                FirstLine(text: "Next · \(ClockText.time(next.start))", calendarIcon: true)
                NameLine(text: next.title, status: next.status)
                if let after = snapshot.afterNext(at: now) {
                    ThirdLine(text: "Then \(ClockText.time(after.start)) \(after.title)")
                }
            } else if let quiet = snapshot.quiet(at: now) {
                FirstLine(text: quiet.hadRows ? "Nothing else today" : "Nothing planned today")
                NameLine(text: WidgetText.quietHead(quiet))
                if let tomorrow = quiet.tomorrow {
                    ThirdLine(text: WidgetText.tomorrow(tomorrow))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(WidgetLink.url(.myDay))
    }

    private struct FirstLine: View {
        let text: String
        var calendarIcon = false

        var body: some View {
            HStack(spacing: 4) {
                if calendarIcon {
                    Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                }
                Text(text)
            }
            .font(.system(size: 13, weight: .semibold))
            .opacity(0.72)
            .lineLimit(1)
        }
    }

    private struct NameLine: View {
        let text: String
        var status: WidgetSnapshot.Status? = nil

        var body: some View {
            HStack(spacing: 5) {
                Text(text)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                switch status {
                case .blocked?:
                    Image(systemName: "lock.fill").font(.system(size: 12)).opacity(0.85)
                case .pending?:
                    Image(systemName: "clock").font(.system(size: 12, weight: .bold)).opacity(0.85)
                case .reminder?:
                    Image(systemName: "circle").font(.system(size: 11, weight: .semibold)).opacity(0.85)
                default:
                    EmptyView()
                }
            }
            .widgetAccentable()
        }
    }

    private struct ThirdLine: View {
        let text: String

        var body: some View {
            Text(text)
                .font(.system(size: 13))
                .opacity(0.8)
                .lineLimit(1)
        }
    }
}

/// 4 · Lock Screen, above the clock: the next plan in one line.
private struct InlineView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        Group {
            if let next = snapshot.next(at: now) {
                Label {
                    Text("\(ClockText.time(next.start)) \(next.title)")
                } icon: {
                    Image(systemName: "calendar")
                }
            } else if let on = snapshot.goingOn(at: now) {
                Label {
                    Text("Now: \(on.title)")
                } icon: {
                    Image(systemName: "calendar")
                }
            } else if let quiet = snapshot.quiet(at: now) {
                Text(WidgetText.quietHead(quiet))
            }
        }
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// Before Holds has written its first snapshot.
private struct NotSetUpView: View {
    var body: some View {
        Text("Open Holds to set up")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Ink.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .widgetURL(WidgetLink.url(.myDay))
    }
}

// MARK: Pieces

/// Build 6K: reads Calendar and Reminders again at once. A tap on a button
/// in a widget always reloads it, and outside its daily budget (Apple,
/// "Keeping a widget up to date"). nil `circle`: the arrow alone (Small).
private struct RefreshButton: View {
    var circle: CGFloat? = nil
    @Environment(\.refreshState) private var state

    var body: some View {
        Button(intent: WidgetRefreshIntent()) {
            if let circle {
                mark(size: (circle * 0.46).rounded())
                    .frame(width: circle, height: circle)
                    .background(Circle().fill(Ink.reminderFill))
            } else {
                mark(size: 12.5)
                    .frame(width: 22, height: 22, alignment: .trailing)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Read the day again")
        .widgetAccentable()
    }

    /// Build 6K.1: one smooth turn per tap while the arrow becomes the
    /// lavender tick (`Ink.workBar`, the lavender end of the Holds stroke),
    /// and back without a turn. 0.9 s, inside the two seconds widgets allow.
    private func mark(size: CGFloat) -> some View {
        Image(systemName: state.done ? "checkmark" : "arrow.clockwise")
            .font(.system(size: size, weight: state.done ? .bold : .semibold))
            .foregroundStyle(state.done ? Ink.workBar : Ink.secondary)
            .contentTransition(.symbolEffect(.replace))
            .rotationEffect(.degrees(Double(state.turn) * 360))
            .animation(.smooth(duration: 0.9), value: state)
    }
}

/// "+" opens the New plan editor in the app.
private struct PlusButton: View {
    /// 30 in Large and 26 next to "Tomorrow" in Medium since 6K, the size
    /// of the arrow next to it (until then 36 and 28).
    var size: CGFloat = 30

    var body: some View {
        Link(destination: WidgetLink.url(.newPlan)) {
            Image(systemName: "plus")
                .font(.system(size: size * 17 / 36, weight: .semibold))
                .foregroundStyle(HoldsPalette.adaptive(dark: HoldsPalette.rgb(230, 244, 240), light: HoldsPalette.rgb(27, 77, 69)))
                .frame(width: size, height: size)
                .background(
                    Circle().fill(LinearGradient(
                        colors: [HoldsPalette.rgb(125, 189, 175, 0.42), HoldsPalette.rgb(96, 152, 141, 0.26)],
                        startPoint: .top, endPoint: .bottom))
                )
                .overlay(Circle().strokeBorder(HoldsPalette.rgb(125, 189, 175, 0.32), lineWidth: 0.5))
        }
        .accessibilityLabel("New plan")
        .widgetAccentable()
    }
}

private struct StatusIcon: View {
    let status: WidgetSnapshot.Status
    let size: CGFloat

    var body: some View {
        switch status {
        case .blocked:
            Image(systemName: "lock.fill")
                .font(.system(size: size))
                .foregroundStyle(Ink.lock)
        case .pending:
            Image(systemName: "clock")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(HoldsPalette.amber)
        case .notBlocked, .plan, .work, .reminder:
            EmptyView()
        }
    }
}

/// The coloured bar at the left of a row; dashed while the block is missing.
private struct StatusBar: View {
    let status: WidgetSnapshot.Status
    var width: CGFloat = 3.5

    var body: some View {
        switch status {
        case .pending:
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(Ink.pendingBar, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .frame(width: width)
        case .blocked, .plan:
            RoundedRectangle(cornerRadius: 2).fill(Ink.blockedBar).frame(width: width)
        case .work:
            RoundedRectangle(cornerRadius: 2).fill(Ink.workBar).frame(width: width)
        case .notBlocked:
            RoundedRectangle(cornerRadius: 2).fill(Ink.mutedBar).frame(width: width)
        case .reminder:
            // Build 5E: a reminder has a circle in place of the bar.
            Image(systemName: "circle")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .frame(width: 12)
                .frame(maxHeight: .infinity)
        }
    }
}
