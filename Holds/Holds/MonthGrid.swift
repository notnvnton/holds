import HoldsUI
import SwiftUI
import SyncCore

/// Month in the big window, from the mockup WinMonth (build M): six weeks,
/// week numbers on the left when they are on in Settings, each day with up
/// to three lines of plans and meetings, then "+N more". All-day events come
/// first, as a capsule. The day on screen before is outlined; a click on a
/// day opens it as Day.
///
/// Stage 6, first build (Anton, 2026-11-28 00:48): a click on a plan's line
/// opens its details card, as in the other views; a click on the rest of the
/// day still opens the day.
///
/// The energy rule from stage 3.7 holds here too: the days and their lines
/// take no clicks and have no hover or tooltip of their own. One click
/// handler on the whole grid works out the day from where the click landed,
/// so moving the mouse over Month costs nothing.
struct MonthGrid: View {
    let model: AppModel
    let onOpen: (Date) -> Void
    /// Edit… on the card: the window opens the day and its editor.
    let onEdit: (DayItem) -> Void
    @Environment(\.colorScheme) private var scheme
    /// The line whose card is open, in the grid's coordinates.
    @State private var detailsAnchor: CGRect?

    /// From the mockup: the week column 34 wide, the weekday row 28 high,
    /// 6 above it.
    private let weekColumn: CGFloat = 34
    private let headerHeight: CGFloat = 28

    var body: some View {
        let calendar = model.weekCalendar
        let days = model.windowDays
        let showsWeeks = model.showWeekNumbers
        let selected = model.detailsSurface == .window ? model.details?.item : nil
        VStack(spacing: 0) {
            header(calendar: calendar, showsWeeks: showsWeeks)
            if days.count == 42 {
                GeometryReader { geometry in
                    let rowHeight = geometry.size.height / 6
                    let lines = MonthDayCell.lines(fitting: rowHeight)
                    let leading = showsWeeks ? weekColumn : 0
                    let columnWidth = max((geometry.size.width - leading) / 7, 1)
                    VStack(spacing: 0) {
                        ForEach(0..<6, id: \.self) { row in
                            HStack(spacing: 0) {
                                if showsWeeks {
                                    weekNumber(MonthDays.weekNumber(of: days[row * 7], calendar: calendar))
                                }
                                ForEach(0..<7, id: \.self) { column in
                                    let day = days[row * 7 + column]
                                    MonthDayCell(
                                        day: day,
                                        month: model.windowMonth,
                                        isSelected: Calendar.current.isDate(day, inSameDayAs: model.windowAnchor),
                                        items: model.windowItems[day] ?? [],
                                        places: model.places(on: day),
                                        reminders: model.reminders(on: day),
                                        ticked: model.tickedReminders,
                                        lines: lines,
                                        selected: selected
                                    ) { onOpen(day) }
                                }
                            }
                            .frame(height: rowHeight)
                            .overlay(alignment: .top) {
                                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard location.x >= leading else { return }
                        let column = min(Int((location.x - leading) / columnWidth), 6)
                        let row = min(max(Int(location.y / max(rowHeight, 1)), 0), 5)
                        let day = days[row * 7 + column]
                        // A plan's line: its card. Worked out from the mockup's
                        // sizes, so the lines still take no clicks of their own.
                        let ordered = MonthDayCell.ordered(model.windowItems[day] ?? [], reminders: model.reminders(on: day))
                        let count = MonthLines.shown(total: ordered.count, lines: lines).shown
                        if let line = MonthLines.line(atY: location.y - CGFloat(row) * rowHeight), line < count {
                            let x = leading + CGFloat(column) * columnWidth + 5
                            let y = CGFloat(row) * rowHeight + MonthLines.top + MonthLines.number + MonthLines.spacing
                                + CGFloat(line) * (MonthLines.lineHeight + MonthLines.spacing)
                            guard case .item(let item) = ordered[line] else {
                                // Build 6D: a reminder's circle ticks it. Build
                                // 6D.2: the rest of its line opens its card, as
                                // in the other views (it opened the day before).
                                if case .reminder(let reminder) = ordered[line] {
                                    if location.x - x < MacReminderLook.tickZone - 4 {
                                        withAnimation(.easeOut(duration: 0.15)) { model.tickReminder(reminder) }
                                    } else {
                                        detailsAnchor = CGRect(x: x, y: y, width: max(columnWidth - 10, 10),
                                                               height: MonthLines.lineHeight)
                                        withAnimation(.easeOut(duration: 0.15)) {
                                            model.showReminderCard(reminder, in: .window)
                                        }
                                    }
                                } else {
                                    onOpen(day)
                                }
                                return
                            }
                            detailsAnchor = CGRect(x: x, y: y, width: max(columnWidth - 10, 10), height: MonthLines.lineHeight)
                            withAnimation(.easeOut(duration: 0.15)) { model.showDetails(item, in: .window) }
                            return
                        }
                        onOpen(day)
                    }
                    .overlay(alignment: .topLeading) {
                        if let details = model.details, model.detailsSurface == .window, let detailsAnchor {
                            DetailsPopover(model: model, details: details, anchor: detailsAnchor,
                                           bounds: CGRect(x: leading, y: 0, width: geometry.size.width - leading,
                                                          height: geometry.size.height)) {
                                onEdit(details.item)
                            }
                        }
                        if let reminder = model.reminderCard, model.detailsSurface == .window, let detailsAnchor {
                            ReminderPopover(model: model, reminder: reminder, anchor: detailsAnchor,
                                            bounds: CGRect(x: leading, y: 0, width: geometry.size.width - leading,
                                                           height: geometry.size.height))
                        }
                    }
                }
            }
        }
        .padding(.top, 6)
    }

    /// "W", then the weekday names from the first day of the week.
    private func header(calendar: Calendar, showsWeeks: Bool) -> some View {
        HStack(spacing: 0) {
            if showsWeeks {
                Text("W")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(MonthInk.color(scheme, 0.38))
                    .frame(width: weekColumn)
            }
            ForEach(Array(MonthDays.symbols(calendar.shortStandaloneWeekdaySymbols, calendar: calendar).enumerated()),
                    id: \.offset) { _, name in
                Text(name)
                    .font(.system(size: 12))
                    .foregroundStyle(MonthInk.color(scheme, 0.58))
                    .padding(.leading, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: headerHeight)
    }

    private func weekNumber(_ number: Int) -> some View {
        Text("\(number)")
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MonthInk.color(scheme, 0.38))
            .padding(.top, 8)
            .frame(width: weekColumn)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityLabel("Week \(number)")
    }
}

/// Text colours of the mockup, given there as white-blue at an alpha in
/// dark; light appearance uses the same alpha on the dark label grey.
enum MonthInk {
    static func color(_ scheme: ColorScheme, _ alpha: Double) -> Color {
        scheme == .dark ? HoldsPalette.rgb(235, 235, 245, alpha) : HoldsPalette.rgb(60, 60, 67, alpha)
    }
}

/// One day of Month: its number on the right, then its lines.
private struct MonthDayCell: View {
    let day: Date
    let month: Date
    let isSelected: Bool
    let items: [DayItem]
    /// Where the person works that day: left of the number, a word for one
    /// place, icons for two (mockup S10nStripViews).
    var places: [WorkPlace] = []
    /// Build 6D: reminders with a time, as lines among the plans.
    var reminders: [ReminderItem] = []
    var ticked: Set<String> = []
    /// Lines that fit under the number, three at most.
    let lines: Int
    /// The plan whose card is open, outlined like a selected plan in the grid.
    let selected: DayItem?
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var scheme

    /// Sizes from the mockup: 5 above, 4 below, a 22-point number, lines
    /// 16 high and 3 apart (`MonthLines`, shared with the click handler).
    static func lines(fitting height: CGFloat) -> Int {
        MonthLines.lines(fitting: height)
    }

    /// All-day events first, then the rest and the reminders by time: the
    /// order of the lines.
    static func ordered(_ items: [DayItem], reminders: [ReminderItem] = []) -> [MonthLine] {
        let timed = items.filter { !$0.isAllDay }.map { MonthLine.item($0) } + reminders.map { MonthLine.reminder($0) }
        return items.filter(\.isAllDay).map { MonthLine.item($0) } + timed.sorted { $0.time < $1.time }
    }

    var body: some View {
        let calendar = Calendar.current
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let ordered = Self.ordered(items, reminders: reminders)
        // Everything fits, or one line less and "+N more" on the last.
        let shown = Array(ordered.prefix(MonthLines.shown(total: ordered.count, lines: lines).shown))
        let more = ordered.count - shown.count
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 0) {
                if !places.isEmpty {
                    PlaceLine(places: places, day: day, iconsOnly: places.count > 1, size: 10.5)
                        .padding(.leading, 1)
                        .layoutPriority(-1)
                }
                Spacer(minLength: 4)
                number(inMonth: inMonth, isToday: calendar.isDateInToday(day))
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                switch line {
                case .item(let item):
                    MonthPill(item: item, isSelected: item == selected)
                case .reminder(let reminder):
                    MonthReminderPill(reminder: reminder, done: ticked.contains(reminder.id))
                }
            }
            if more > 0, lines > 0 {
                Text("+\(more) more")
                    .font(.system(size: 10.5))
                    .foregroundStyle(MonthInk.color(scheme, 0.58))
                    .padding(.leading, 5)
            }
        }
        .padding(.top, 5)
        .padding(.horizontal, 5)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(calendar.isDateInWeekend(day) ? Color.primary.opacity(0.025) : Color.clear)
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 0.5)
        }
        .overlay {
            if isSelected {
                Rectangle().strokeBorder(HoldsPalette.rgb(125, 189, 175, 0.8), lineWidth: 1.5)
            }
        }
        .clipped()
        // VoiceOver still opens the day; the mouse goes through the grid's
        // one click handler.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityHint("Opens the day")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
    }

    /// The day's number; the 1st of the next month as "Dec 1". Today in
    /// the sage circle.
    private func number(inMonth: Bool, isToday: Bool) -> some View {
        let calendar = Calendar.current
        let dayNumber = calendar.component(.day, from: day)
        let namesMonth = !inMonth && dayNumber == 1
        let label = namesMonth ? "\(day.formatted(.dateTime.month(.abbreviated))) \(dayNumber)" : "\(dayNumber)"
        return Text(label)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : MonthInk.color(scheme, 0.28)))
            .padding(.horizontal, namesMonth ? 6 : 0)
            .frame(minWidth: 22, minHeight: 22)
            .background {
                if isToday {
                    Capsule().fill(LinearGradient(
                        colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                        startPoint: .top, endPoint: .bottom))
                }
            }
    }
}

/// One line of a day in Month: a plan or meeting, or a reminder (build 6D).
enum MonthLine {
    case item(DayItem)
    case reminder(ReminderItem)

    var time: Date {
        switch self {
        case .item(let item): return item.interval.start
        case .reminder(let reminder): return reminder.due
        }
    }
}

/// A reminder in Month, 16 points high like the plans: the circle, the
/// title, the time on the right, on the grey of the grid's reminder rows.
private struct MonthReminderPill: View {
    let reminder: ReminderItem
    let done: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4)
        HStack(spacing: 4) {
            MacTickMark(done: done, size: 9)
            Text(reminder.title.isEmpty ? "(No title)" : reminder.title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(done ? MacReminderLook.secondary(scheme) : MacReminderLook.text(scheme))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ClockText.time(reminder.due))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(MacReminderLook.secondary(scheme))
                .fixedSize()
        }
        .padding(.horizontal, 5)
        .frame(height: 16)
        .background(shape.fill(MacReminderLook.fill(scheme)))
        .overlay(shape.strokeBorder(MacReminderLook.edge(scheme), lineWidth: 0.5))
    }
}

/// A plan or meeting in Month, 16 points high: the title, the start time on
/// the right. Blocked plans carry a lock, plans not blocked yet a dashed
/// outline and an amber clock, as in the day grid. All-day events are a
/// capsule with the title only.
private struct MonthPill: View {
    let item: DayItem
    var isSelected = false
    @Environment(\.colorScheme) private var scheme

    /// A past plan that never got a block is drawn calmly, as in the grid.
    private var isPastPending: Bool {
        item.kind == .personal(.pending) && item.isPast()
    }

    private var tint: HoldsPalette.Tint {
        if isPastPending { return HoldsPalette.hold(scheme) }
        switch item.kind {
        case .work: return HoldsPalette.work(scheme)
        case .personal(.notBlocked): return HoldsPalette.muted(scheme)
        case .personal: return HoldsPalette.hold(scheme)
        }
    }

    /// Build 10A.2: an invitation not answered yet, or answered Maybe.
    private var openInvite: MyAnswer? {
        guard item.kind == .work, let answer = item.myAnswer, answer.isOpen else { return nil }
        return answer
    }

    private var isOutline: Bool {
        (item.kind == .personal(.pending) && !isPastPending) || openInvite != nil
    }

    /// Build 10A.2b (mockup S10fDeclined): faint, title struck through.
    private var isDeclined: Bool {
        item.kind == .work && item.myAnswer == .notGoing
    }

    private var symbol: (name: String, color: Color?)? {
        if isPastPending { return nil }
        switch item.kind {
        case .personal(.blocked): return ("lock.fill", nil)
        case .personal(.pending): return ("clock", HoldsPalette.amber)
        case .personal(.notBlocked): return ("minus.circle", nil)
        case .personal(.plain), .work: return nil
        }
    }

    private var title: String {
        item.title.isEmpty ? "(No title)" : item.title
    }

    var body: some View {
        Group {
            if item.isAllDay {
                allDay
            } else {
                timed
            }
        }
        // Selected as in the mockup: a light outline and a soft ring.
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(HoldsPalette.rgb(169, 216, 204), lineWidth: 1)
                    .padding(-0.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(HoldsPalette.rgb(125, 189, 175, 0.28), lineWidth: 2)
                            .padding(-2)
                    )
            }
        }
    }

    private var allDay: some View {
        let tint = item.kind == .work ? HoldsPalette.work(scheme) : HoldsPalette.hold(scheme)
        return Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(tint.title)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 16)
            .background(LinearGradient(colors: [tint.top, tint.bottom], startPoint: .top, endPoint: .bottom),
                        in: Capsule())
    }

    private var timed: some View {
        let tint = self.tint
        let shape = RoundedRectangle(cornerRadius: 4)
        return HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol.name)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(symbol.color ?? tint.title.opacity(0.85))
            }
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .strikethrough(isDeclined)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(ClockText.time(item.interval.start))
                .font(.system(size: 10.5).monospacedDigit())
                .opacity(0.62)
                .fixedSize()
        }
        .foregroundStyle(isDeclined ? tint.title.opacity(scheme == .dark ? 0.62 : 0.72) : tint.title)
        .padding(.horizontal, 5)
        .frame(height: 16)
        .background {
            if !isOutline {
                shape.fill(LinearGradient(colors: isDeclined ? [tint.top.opacity(0.25), tint.bottom.opacity(0.25)] : [tint.top, tint.bottom],
                                          startPoint: .top, endPoint: .bottom))
            } else if openInvite == .maybe {
                shape.fill(LinearGradient(colors: [tint.top.opacity(0.4), tint.bottom.opacity(0.4)],
                                          startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay {
            if isOutline {
                shape.strokeBorder(tint.bar, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .opacity(isPastPending ? 0.7 : 1)
    }
}
