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
// Build 6Ж, mockup S6fWidgetMedium (variant A, approved 2026-11-28 16:41):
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
}

nonisolated struct MyDayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry {
        DayEntry(date: Date(), snapshot: .sample(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        let now = Date()
        let stored = WidgetSnapshotStore.load()
        completion(DayEntry(date: now, snapshot: stored ?? (context.isPreview ? .sample(now: now) : nil)))
    }

    /// An entry for every start and end still to come, so "Now" and "Next"
    /// move on by themselves. When the snapshot turns six hours old, WidgetKit
    /// asks again: by then the app has usually written a newer one.
    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshotStore.load()
        CalendarProbe.note(snapshot: snapshot, now: now)
        guard let snapshot else {
            completion(Timeline(entries: [DayEntry(date: now, snapshot: nil)], policy: .never))
            return
        }
        let entries = snapshot.entryDates(from: now).map { DayEntry(date: $0, snapshot: snapshot) }
        let staleAt = snapshot.madeAt.addingTimeInterval(WidgetSnapshot.staleAfter)
        completion(Timeline(entries: entries, policy: staleAt > now ? .after(staleAt) : .atEnd))
    }
}

/// Decision 3 of stage 5: can the widget read the calendars itself? One line
/// per timeline into the shared notes; the app copies them into its
/// background log. Only reads, never asks for access.
enum CalendarProbe {
    nonisolated static func note(snapshot: WidgetSnapshot?, now: Date) {
        let status = EKEventStore.authorizationStatus(for: .event)
        var text = "Widget timeline. Calendar access in the widget: \(name(of: status))"
        if status == .fullAccess {
            let store = EKEventStore()
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
            let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            text += ", \(store.calendars(for: .event).count) calendars, \(events.count) events today"
        }
        if let snapshot {
            text += ". Snapshot \(Int(now.timeIntervalSince(snapshot.madeAt) / 60)) min old, \(snapshot.items.count) rows"
        } else {
            text += ". No snapshot yet"
        }
        WidgetSnapshotStore.noteFromWidget(text, at: now)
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
    static let stale = HoldsPalette.adaptive(dark: HoldsPalette.rgb(226, 192, 138), light: HoldsPalette.rgb(158, 104, 22))
    static let blockedBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175), light: HoldsPalette.rgb(94, 156, 145))
    static let pendingBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(125, 189, 175, 0.78), light: HoldsPalette.rgb(94, 156, 145, 0.8))
    static let workBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(140, 159, 214), light: HoldsPalette.rgb(115, 136, 196))
    static let mutedBar = HoldsPalette.adaptive(dark: HoldsPalette.rgb(150, 150, 158), light: HoldsPalette.rgb(130, 130, 138))
    static let circle = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.75), light: HoldsPalette.rgb(60, 60, 67, 0.72))
    static let reminderFill = HoldsPalette.adaptive(dark: Color.white.opacity(0.08), light: Color.black.opacity(0.05))
    static let hairline = HoldsPalette.adaptive(dark: Color.white.opacity(0.10), light: Color.black.opacity(0.09))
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

    /// The quiet line's head (decision 2026-11-27).
    static func quietHead(_ quiet: WidgetSnapshot.Quiet) -> String {
        switch quiet.mood {
        case .chill: return "Time to chill ☕️"
        case .evening: return "Evening's all yours 🌙"
        case .freeDay: return "A free day 🌤️"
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
            .containerBackground(for: .widget) { background }
    }

    @ViewBuilder private var content: some View {
        if let snapshot = entry.snapshot {
            switch family {
            case .systemMedium: MediumView(snapshot: snapshot, now: entry.date)
            case .systemLarge: LargeView(snapshot: snapshot, now: entry.date)
            case .accessoryRectangular: RectangularView(snapshot: snapshot, now: entry.date)
            case .accessoryInline: InlineView(snapshot: snapshot, now: entry.date)
            default: SmallView(snapshot: snapshot, now: entry.date)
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
/// "Nothing else planned today". While the snapshot is old, the stale line
/// takes the second row's room, so one row is shown.
private struct SmallView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        TodayColumn(snapshot: snapshot, now: now)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Ink.primary)
            .widgetURL(WidgetLink.url(.myDay))
    }
}

/// Today as Small shows it (6E). Since 6Ж also Medium's left column, where
/// rows open their events, the quiet line is smaller to fit half the width,
/// and tomorrow has its own column instead of the "Tomorrow 09:00" line.
private struct TodayColumn: View {
    let snapshot: WidgetSnapshot
    let now: Date
    var inMedium = false

    var body: some View {
        let stale = snapshot.isStale(at: now)
        let small = snapshot.smallRows(at: now, limit: stale ? 1 : WidgetSnapshot.smallRowLimit)
        let on = small.shown.isEmpty ? snapshot.goingOn(at: now) : nil
        VStack(alignment: .leading, spacing: 0) {
            DateMark(date: now)
            VStack(alignment: .leading, spacing: 6) {
                if !small.shown.isEmpty {
                    ShortList(rows: small, links: inMedium)
                    if small.hidden.isEmpty, small.shown.count == 1 {
                        NothingElseLine()
                    }
                } else if let on {
                    OpenRow(item: on, detail: "Now · until \(ClockText.time(on.end))", link: inMedium)
                    NothingElseLine()
                } else if let quiet = snapshot.quiet(at: now) {
                    QuietBlock(quiet: quiet, compact: inMedium)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            if stale {
                StaleLine()
            } else if !inMedium, small.shown.isEmpty, on == nil, let tomorrow = snapshot.quiet(at: now)?.tomorrow {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.shown.enumerated()), id: \.offset) { _, item in
                OpenRow(item: item, detail: WidgetText.when(item), link: links)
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

    var body: some View {
        if link {
            Link(destination: WidgetText.link(item)) {
                WidgetRow(item: item, detail: detail, even: true)
            }
        } else {
            WidgetRow(item: item, detail: detail, even: true)
        }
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
            }
            .frame(height: size + 4, alignment: .bottom)
        }
        .frame(height: size + 4)
    }

    private func words(_ weekday: Date.FormatStyle.Symbol.Weekday,
                       _ month: Date.FormatStyle.Symbol.Month) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date.formatted(.dateTime.month(month)))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .fixedSize()
            Text(date.formatted(.dateTime.weekday(weekday)))
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .fixedSize()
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
    /// (6Ж.1, Anton 16:48: tomorrow's rows sat higher than today's). A
    /// reminder's name sits 3 pt into its box; without this a plan's name
    /// starts at the top. Small, Medium and, since 6L, Large.
    /// Build 6L: one fixed height for both kinds. A reminder's row could be
    /// squeezed in a tight widget (its time shrinks to 0.85), a plan's could
    /// not, so the columns of Medium drifted apart row by row. With the same
    /// head, gap and row height, today's and tomorrow's rows stand in pairs.
    var even = false

    /// 13 pt name + 1 + 11.5 pt time ≈ 30.2 pt, with 3 pt above and below.
    static let evenHeight: CGFloat = 36

    var body: some View {
        if item.status == .reminder {
            HStack(spacing: 7) {
                Circle()
                    .strokeBorder(Ink.circle, lineWidth: 1.6)
                    .frame(width: 12, height: 12)
                text
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(height: even ? Self.evenHeight : nil)
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.reminderFill))
            .padding(.horizontal, -6)
        } else if even {
            HStack(spacing: 7) {
                StatusBar(status: item.status, width: 3)
                text
            }
            .padding(.vertical, 3)
            .frame(height: Self.evenHeight)
        } else {
            HStack(spacing: 7) {
                StatusBar(status: item.status, width: 3)
                text
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(item.title)
                    .font(.system(size: titleSize, weight: .semibold))
                    .lineLimit(1)
                StatusIcon(status: item.status, size: 9)
            }
            Text(detail)
                .font(.system(size: detailSize))
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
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

/// 2 · Medium (build 6Ж, mockup S6fWidgetMedium, variant A, approved
/// 2026-11-28 16:41): today on the left, as in Small, and tomorrow on the
/// right by the same rule, "+" next to its head. Until 6Ж: the day's count
/// on the left and the next three rows on the right (6B).
private struct MediumView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            TodayColumn(snapshot: snapshot, now: now, inMedium: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            TomorrowColumn(snapshot: snapshot, now: now)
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

    var body: some View {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let rows = snapshot.tomorrowRows(at: now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 6) {
                Text("Tomorrow · \(day.formatted(.dateTime.weekday(.abbreviated)))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .padding(.bottom, 2)
                Spacer(minLength: 0)
                PlusButton(size: 28)
            }
            .frame(height: 32)
            Group {
                if rows.shown.isEmpty {
                    FreeDay(day: day)
                } else {
                    ShortList(rows: rows, links: true)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
        }
    }
}

/// 3 · Large (build 6L, mockup S6lOnbWidget, variant A, Anton 2026-11-29
/// 12:05): the date mark with "+", today on top, a hairline, then
/// "Tomorrow · Mon" from the middle. Three lines in each half: three rows, or
/// two rows and "+N more, until …"; rows as in Small and Medium, the same
/// height and gap. Until 6L: up to six of today's rows, finished ones
/// dimmed, and the day's count at the foot (6B).
private struct LargeView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    /// Room for three rows, so tomorrow starts at the same place every time.
    private static let half: CGFloat = 3 * WidgetRow.evenHeight + 2 * 6

    var body: some View {
        let stale = snapshot.isStale(at: now)
        let today = snapshot.largeTodayRows(at: now)
        let on = today.shown.isEmpty ? snapshot.goingOn(at: now) : nil
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        // The stale line takes tomorrow's third line.
        let tomorrow = stale
            ? WidgetSnapshot.fit(snapshot.tomorrowRows(at: now, limit: .max).shown, lines: 2)
            : snapshot.largeTomorrowRows(at: now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                DateMark(date: now, size: 34)
                Spacer(minLength: 0)
                PlusButton()
            }
            VStack(alignment: .leading, spacing: 6) {
                if !today.shown.isEmpty {
                    ShortList(rows: today, links: true)
                } else if let on {
                    OpenRow(item: on, detail: "Now · until \(ClockText.time(on.end))", link: true)
                    NothingElseLine()
                } else if let quiet = snapshot.quiet(at: now) {
                    QuietBlock(quiet: quiet)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.half, maxHeight: Self.half, alignment: .topLeading)
            .padding(.top, 10)
            Rectangle().fill(Ink.hairline).frame(height: 0.5)
                .padding(.top, 8)
            Text("Tomorrow · \(day.formatted(.dateTime.weekday(.abbreviated)))")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .padding(.top, 7)
            Group {
                if tomorrow.shown.isEmpty {
                    FreeDay(day: day)
                } else {
                    ShortList(rows: tomorrow, links: true)
                }
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
            if stale {
                StaleLine()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// "Nothing planned · A free Monday" when tomorrow is empty (6Ж; shared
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
    /// Half of Medium (6Ж): the row sizes, so it fits next to tomorrow.
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 3) {
            Text(WidgetText.quietHead(quiet))
                .font(.system(size: compact ? 13 : 17, weight: .semibold))
                .lineLimit(compact ? 2 : 1)
                .minimumScaleFactor(0.85)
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

/// 6 · The snapshot is six hours old: in place of the summary line.
private struct StaleLine: View {
    var body: some View {
        Text("Open Holds to update")
            .font(.system(size: 12))
            .foregroundStyle(Ink.stale)
    }
}

/// "+" opens the New plan editor in the app.
private struct PlusButton: View {
    /// 36 in Large; 28 next to "Tomorrow" in Medium (6Ж).
    var size: CGFloat = 36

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
        case .notBlocked, .work, .reminder:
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
        case .blocked:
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
