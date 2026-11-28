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

    /// Medium: "2 blocked" over "1 not blocked yet".
    static func short(_ summary: WidgetSnapshot.Summary) -> String {
        var lines: [String] = []
        if summary.blocked > 0 { lines.append("\(summary.blocked) blocked") }
        if summary.pending > 0 { lines.append("\(summary.pending) not blocked yet") }
        if lines.isEmpty, summary.meetings > 0 {
            lines.append("\(summary.meetings) \(summary.meetings == 1 ? "meeting" : "meetings")")
        }
        return lines.isEmpty ? "Nothing planned" : lines.joined(separator: "\n")
    }

    /// Medium's left column says nothing when there is nothing to count:
    /// the quiet line on the right says it (variant 9).
    static func shortOrNil(_ summary: WidgetSnapshot.Summary) -> String? {
        let text = short(summary)
        return text == "Nothing planned" ? nil : text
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
/// the date as on the app icon, the next row by its kind, then the rest of
/// the day in one line, like "2 Ereignisse" in Calendar's widget.
private struct SmallView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let next = snapshot.next(at: now)
        let on = next == nil ? snapshot.goingOn(at: now) : nil
        let rest = snapshot.rest(at: now)
        VStack(alignment: .leading, spacing: 0) {
            DateMark(date: now)
            VStack(alignment: .leading, spacing: 6) {
                if let next {
                    WidgetRow(item: next, detail: WidgetText.when(next))
                    if !rest.isEmpty {
                        MoreRow(rest: rest)
                    } else {
                        Text("Nothing else planned today")
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.secondary)
                            .padding(.top, 4)
                    }
                } else if let on {
                    WidgetRow(item: on, detail: "Now · until \(ClockText.time(on.end))")
                    Text("Nothing else planned today")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.secondary)
                        .padding(.top, 4)
                } else if let quiet = snapshot.quiet(at: now) {
                    QuietBlock(quiet: quiet)
                }
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            if snapshot.isStale(at: now) {
                StaleLine()
            } else if next == nil, on == nil, let tomorrow = snapshot.quiet(at: now)?.tomorrow {
                Text(WidgetText.tomorrow(tomorrow))
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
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
            ViewThatFits(in: .horizontal) {
                weekday(.wide)
                weekday(.abbreviated)
            }
            .frame(height: size + 4, alignment: .bottom)
        }
        .frame(height: size + 4)
    }

    private func weekday(_ style: Date.FormatStyle.Symbol.Weekday) -> some View {
        Text(date.formatted(.dateTime.weekday(style)))
            .font(.system(size: 13, weight: .bold))
            .lineLimit(1)
            .fixedSize()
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
            .background(RoundedRectangle(cornerRadius: 8).fill(Ink.reminderFill))
            .padding(.horizontal, -6)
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

/// "2 more things planned", from the widget's left edge, and under it the
/// time from the first start to the last end. Build 6D.2 (Anton 13:50 "это
/// же ужас", mockup S6d2Reminders, variant A): no marks for the kinds any
/// more, one empty circle per reminder read as noise at this size; Medium
/// and Large still show the kinds.
private struct MoreRow: View {
    let rest: [WidgetSnapshot.Item]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(WidgetSnapshot.moreLine(rest.count))
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(span)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
        }
    }

    private var span: String {
        guard let first = rest.first else { return "" }
        let end = rest.map(\.end).max() ?? first.end
        return end > first.start ? ClockText.range(first.start, end) : ClockText.time(first.start)
    }
}

/// 2 · Medium: the date mark and the day's count on the left with "+", the
/// next three on the right, each by its kind (build 6B).
private struct MediumView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let rows = Array(snapshot.upcoming(at: now).prefix(3))
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                DateMark(date: now, size: 30)
                Group {
                    if snapshot.isStale(at: now) {
                        StaleLine()
                    } else if let summary = WidgetText.shortOrNil(snapshot.summary(on: now, now: now)) {
                        Text(summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
                PlusButton()
            }
            .frame(width: 104, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                if rows.isEmpty, let quiet = snapshot.quiet(at: now) {
                    Spacer(minLength: 0)
                    QuietBlock(quiet: quiet)
                    Spacer(minLength: 0)
                    if let tomorrow = quiet.tomorrow {
                        Text(WidgetText.tomorrow(tomorrow))
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                    }
                } else {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                        Link(destination: WidgetText.link(item)) {
                            WidgetRow(item: item, detail: WidgetText.detail(item, now: now))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// 3 · Large: the date mark with "+", the day's rows by kind, finished ones
/// dimmed, and the count at the foot (build 6B).
private struct LargeView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    /// Six rows fit; four when the quiet line takes the foot. With more,
    /// finished rows go first, so what is on now and still to come stays.
    private static func rows(_ all: [WidgetSnapshot.Item], now: Date, limit: Int) -> [WidgetSnapshot.Item] {
        var rows = all
        while rows.count > limit, let past = rows.firstIndex(where: { $0.isPast(at: now) }) {
            rows.remove(at: past)
        }
        return Array(rows.prefix(limit))
    }

    var body: some View {
        let quiet = snapshot.quiet(at: now)
        let rows = Self.rows(snapshot.items(on: now).filter { !$0.isAllDay }, now: now, limit: quiet == nil ? 6 : 4)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                DateMark(date: now, size: 34)
                Spacer(minLength: 0)
                PlusButton()
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                    Link(destination: WidgetText.link(item)) {
                        WidgetRow(item: item, detail: WidgetText.detail(item, now: now), titleSize: 14, detailSize: 12)
                            .opacity(item.isPast(at: now) ? 0.45 : 1)
                    }
                }
            }
            .padding(.top, 12)
            if let quiet {
                VStack(alignment: .leading, spacing: 3) {
                    if !rows.isEmpty {
                        Rectangle().fill(Ink.hairline).frame(height: 0.5)
                            .padding(.bottom, 9)
                    }
                    QuietBlock(quiet: quiet)
                    if let tomorrow = quiet.tomorrow {
                        Text(WidgetText.tomorrow(tomorrow))
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 12)
            }
            Spacer(minLength: 0)
            if snapshot.isStale(at: now) {
                StaleLine()
            } else if !rows.isEmpty {
                Text(WidgetText.long(snapshot.summary(on: now, now: now),
                                     reminders: snapshot.items(on: now).filter { $0.status == .reminder }.count))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Ink.primary)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// The quiet line once nothing is on or to come today: a head with an emoji
/// and what it means. On the Lock Screen iOS draws it in one colour.
private struct QuietBlock: View {
    let quiet: WidgetSnapshot.Quiet

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(WidgetText.quietHead(quiet))
                .font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Text(WidgetText.quietDetail(quiet))
                .font(.system(size: 13))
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
    var body: some View {
        Link(destination: WidgetLink.url(.newPlan)) {
            Image(systemName: "plus")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(HoldsPalette.adaptive(dark: HoldsPalette.rgb(230, 244, 240), light: HoldsPalette.rgb(27, 77, 69)))
                .frame(width: 36, height: 36)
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
