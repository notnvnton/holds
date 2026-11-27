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

private enum Ink {
    static let accent = HoldsPalette.rgb(143, 211, 196)
    static let secondary = HoldsPalette.rgb(235, 235, 245, 0.62)
    static let lock = HoldsPalette.rgb(156, 207, 196)
    static let stale = HoldsPalette.rgb(226, 192, 138)
    static let blockedBar = HoldsPalette.rgb(125, 189, 175)
    static let pendingBar = HoldsPalette.rgb(125, 189, 175, 0.78)
    static let workBar = HoldsPalette.rgb(140, 159, 214)
    static let mutedBar = HoldsPalette.rgb(150, 150, 158)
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

    /// Large: the line My day shows.
    static func long(_ summary: WidgetSnapshot.Summary) -> String {
        var parts: [String] = []
        if summary.blocked > 0 { parts.append("\(summary.blocked) \(summary.blocked == 1 ? "plan" : "plans") blocked at work") }
        if summary.pending > 0 { parts.append("\(summary.pending) not blocked yet") }
        if summary.meetings > 0 { parts.append("\(summary.meetings) \(summary.meetings == 1 ? "meeting" : "meetings")") }
        return parts.isEmpty ? "Nothing planned" : parts.joined(separator: " · ")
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

    var body: some View {
        content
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
            ZStack {
                LinearGradient(colors: [HoldsPalette.rgb(37, 39, 44), HoldsPalette.rgb(24, 25, 29)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [HoldsPalette.rgb(111, 168, 153, 0.16), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 200)
            }
        }
    }
}

/// 1 · Small: the next plan or meeting, its block, how many more today.
private struct SmallView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let next = snapshot.next(at: now)
        VStack(alignment: .leading, spacing: 0) {
            Text(WidgetText.day(now))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Ink.accent)
                .widgetAccentable()
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.secondary)
                    SmallRow(item: next, detail: WidgetText.when(next))
                }
                .padding(.top, 10)
            } else if let on = snapshot.goingOn(at: now) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Now")
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.secondary)
                    SmallRow(item: on, detail: "until \(ClockText.time(on.end))")
                }
                .padding(.top, 10)
            } else if let quiet = snapshot.quiet(at: now) {
                QuietBlock(quiet: quiet)
                    .padding(.top, 10)
            }
            Spacer(minLength: 0)
            if snapshot.isStale(at: now) {
                StaleLine()
            } else if let tomorrow = snapshot.quiet(at: now)?.tomorrow {
                Text(WidgetText.tomorrow(tomorrow))
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            } else if snapshot.moreAfterNext(at: now) > 0 {
                Text("\(snapshot.moreAfterNext(at: now)) more today")
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

/// Small's one event, drawn like a Large row (Anton, 2026-11-27 22:23): the
/// bar on the left, dashed while the block is missing, and the lock or clock
/// on the right, in place of the "Blocked at work" line.
private struct SmallRow: View {
    let item: WidgetSnapshot.Item
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            StatusBar(status: item.status)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    StatusIcon(status: item.status, size: 11)
                }
                Text(detail)
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 2 · Medium: the day and its count on the left with "+", the next three on the right.
private struct MediumView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    var body: some View {
        let rows = Array(snapshot.upcoming(at: now).prefix(3))
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.accent)
                    .widgetAccentable()
                Text(WidgetText.day(now))
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Group {
                    if snapshot.isStale(at: now) {
                        StaleLine()
                    } else if let summary = WidgetText.shortOrNil(snapshot.summary(on: now, now: now)) {
                        Text(summary)
                            .font(.system(size: 12))
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .padding(.top, 4)
                Spacer(minLength: 0)
                PlusButton()
            }
            .frame(width: 104, alignment: .leading)

            VStack(alignment: .leading, spacing: 0) {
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
                            MediumRow(item: item, now: now)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity)
        .foregroundStyle(.white)
        .widgetURL(WidgetLink.url(.myDay))
    }
}

private struct MediumRow: View {
    let item: WidgetSnapshot.Item
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            StatusBar(status: item.status)
                .padding(.vertical, 3)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                    StatusIcon(status: item.status, size: 10)
                }
                Text(item.isGoingOn(at: now)
                     ? "Now · until \(ClockText.time(item.end))"
                     : WidgetText.when(item))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 42)
    }
}

/// 3 · Large: the whole day in order, past rows dimmed, the current one "Now".
private struct LargeView: View {
    let snapshot: WidgetSnapshot
    let now: Date

    /// Six rows fit. With more, finished rows go first, so what is on now and
    /// still to come stays.
    private static func rows(_ all: [WidgetSnapshot.Item], now: Date) -> [WidgetSnapshot.Item] {
        let limit = 6
        var rows = all
        while rows.count > limit, let past = rows.firstIndex(where: { $0.isPast(at: now) }) {
            rows.remove(at: past)
        }
        return Array(rows.prefix(limit))
    }

    var body: some View {
        let rows = Self.rows(snapshot.items(on: now).filter { !$0.isAllDay }, now: now)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Ink.accent)
                        .widgetAccentable()
                    Text(WidgetText.day(now))
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                PlusButton()
            }
            Group {
                if snapshot.isStale(at: now) {
                    StaleLine()
                } else if !rows.isEmpty {
                    Text(WidgetText.long(snapshot.summary(on: now, now: now)))
                        .font(.system(size: 12))
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                    Link(destination: WidgetText.link(item)) {
                        LargeRow(item: item, now: now)
                    }
                }
            }
            .padding(.top, 10)
            if !rows.isEmpty { Spacer(minLength: 0) }
            if let quiet = snapshot.quiet(at: now) {
                // Variant 10: at the foot, under the day's rows and a
                // hairline; right under the date when the day had none.
                VStack(alignment: .leading, spacing: 3) {
                    if !rows.isEmpty {
                        Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.5)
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
            }
            if rows.isEmpty { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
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

private struct LargeRow: View {
    let item: WidgetSnapshot.Item
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            Text(ClockText.time(item.start))
                .font(.system(size: 13))
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .frame(width: WidgetText.uses12Hour ? 62 : 40, alignment: .leading)
            StatusBar(status: item.status)
                .padding(.vertical, 5)
            Text(item.title)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            if item.isGoingOn(at: now) {
                Text("Now")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Ink.accent)
            }
            StatusIcon(status: item.status, size: 11)
        }
        .frame(height: 34)
        .opacity(item.isPast(at: now) ? 0.45 : 1)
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
                .foregroundStyle(HoldsPalette.rgb(230, 244, 240))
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

    var body: some View {
        switch status {
        case .pending:
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(Ink.pendingBar, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .frame(width: 3.5)
        case .blocked:
            RoundedRectangle(cornerRadius: 2).fill(Ink.blockedBar).frame(width: 3.5)
        case .work:
            RoundedRectangle(cornerRadius: 2).fill(Ink.workBar).frame(width: 3.5)
        case .notBlocked:
            RoundedRectangle(cornerRadius: 2).fill(Ink.mutedBar).frame(width: 3.5)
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
