import HoldsUI
import SwiftUI
import SyncCore

/// Month, as in the mockup iMonth: the month in a frosted card, a dot under
/// days with personal plans, and the picked day's events below. The first
/// tap picks a day, a second tap on it opens it as Day. A swipe across the
/// card turns the month. Build M: the first day of the week and week numbers
/// from Settings (mockups iSettings, iMonthWeeks).
struct MonthView: View {
    let state: MyDayState
    let store: DayStore
    /// The system calendar with the first weekday from Settings.
    let calendar: Calendar
    let showsWeekNumbers: Bool
    let perform: (EventAction, DayItem) -> Void
    @State private var boxes: [DayBox] = []

    var body: some View {
        let days = MonthDays.grid(of: state.monthStart, calendar: calendar)
        VStack(alignment: .leading, spacing: 12) {
            MonthCard(month: state.monthStart, selected: state.monthSelected, days: days, calendar: calendar,
                      showsWeekNumbers: showsWeekNumbers, boxes: boxes) { day in
                state.pickInMonth(day)
            }
            DayList(box: store.box(for: state.monthSelected), places: store.places.on(state.monthSelected),
                    perform: perform, ticks: store.ticks,
                    openReminder: { store.openReminder?($0) },
                    tickReminder: { store.tickReminder?($0) })
            Spacer(minLength: 0)
        }
        // A swipe anywhere in Month turns it, the empty space under the list
        // included (Anton, build V2). Alongside the day buttons: as a plain
        // gesture the buttons took every touch (build V).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let dx = value.translation.width
                    guard abs(dx) > 60, abs(dx) > abs(value.translation.height) else { return }
                    withAnimation(.easeOut(duration: 0.2)) { state.shiftMonth(by: dx < 0 ? 1 : -1) }
                }
        )
        .onAppear { boxes = store.monthBoxes(days) }
        .onChange(of: state.monthStart) { _, start in
            boxes = store.monthBoxes(MonthDays.grid(of: start, calendar: calendar))
        }
        // Another first day of the week shifts every day of the grid.
        .onChange(of: calendar.firstWeekday) { _, _ in
            boxes = store.monthBoxes(MonthDays.grid(of: state.monthStart, calendar: calendar))
        }
    }
}

/// The month grid in its card. Sizes from the mockup: weekday letters 11,
/// numbers 16 in 34-point circles, dots 5, rows 46 apart by 2. With week
/// numbers, a 20-point column on the left with no heading (iMonthWeeks).
private struct MonthCard: View {
    let month: Date
    let selected: Date
    let days: [Date]
    let calendar: Calendar
    let showsWeekNumbers: Bool
    let boxes: [DayBox]
    let pick: (Date) -> Void

    private var symbols: [String] {
        MonthDays.symbols(calendar.veryShortStandaloneWeekdaySymbols, calendar: calendar)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Grid(horizontalSpacing: 0, verticalSpacing: 2) {
            GridRow {
                if showsWeekNumbers {
                    Color.clear.frame(width: 20, height: 1)
                }
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Ink.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<6, id: \.self) { row in
                GridRow {
                    if showsWeekNumbers, days.count == 42 {
                        WeekNumberCell(number: MonthDays.weekNumber(of: days[row * 7], calendar: calendar))
                    }
                    ForEach(0..<7, id: \.self) { column in
                        let index = row * 7 + column
                        let day = days[index]
                        MonthCell(day: day, month: month, selected: selected,
                                  box: index < boxes.count && boxes[index].day == day ? boxes[index] : nil) {
                            pick(day)
                        }
                    }
                }
            }
        }
        .padding(.top, 12)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .background {
            shape.fill(LinearGradient(colors: [Ink.glass(0.075), Ink.glass(0.045)],
                                      startPoint: .top, endPoint: .bottom))
                .overlay(shape.strokeBorder(Ink.veil(0.06), lineWidth: 0.5))
                .overlay(shape.strokeBorder(LinearGradient(colors: [Ink.veil(0.10), .clear],
                                                           startPoint: .top, endPoint: .center), lineWidth: 0.5))
        }
    }
}

private struct MonthCell: View {
    let day: Date
    let month: Date
    let selected: Date
    /// Watched on its own, so a day read again redraws one cell.
    let box: DayBox?
    let pick: () -> Void

    var body: some View {
        let calendar = Calendar.current
        let inMonth = calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: selected)
        Button(action: pick) {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 16, weight: inMonth ? .medium : .regular).monospacedDigit())
                    .foregroundStyle(isToday ? Color.white : (inMonth ? Ink.primary : Ink.tertiary))
                    .frame(width: 34, height: 34)
                    .background {
                        if isToday {
                            Circle().fill(LinearGradient(
                                colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                                startPoint: .top, endPoint: .bottom))
                        } else if isSelected {
                            Circle().strokeBorder(Tone.sage, lineWidth: 1.5)
                        }
                    }
                Circle()
                    .fill(HoldsPalette.rgb(125, 176, 164))
                    .frame(width: 5, height: 5)
                    .opacity(inMonth && (box?.hasPersonalPlan ?? false) ? 1 : 0)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityHint(isSelected ? "Tap again to open the day" : "")
    }
}

/// A week's number beside its row, level with the day circles: the same
/// 34-point band and 5-point dot space as a day, 11 medium, faint.
private struct WeekNumberCell: View {
    let number: Int

    var body: some View {
        VStack(spacing: 3) {
            Text("\(number)")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Ink.tertiary)
                .frame(width: 20, height: 34)
            Color.clear.frame(width: 20, height: 5)
        }
        .frame(width: 20)
        .frame(minHeight: 46)
        .accessibilityLabel("Week \(number)")
    }
}

/// The picked day's events: time on the left, the event card on the right.
/// A tap opens the event, a long press shows the same menu as in the grid.
private struct DayList: View {
    let box: DayBox
    /// Where the person works that day, under the date (mockup
    /// S10nStripViews): the grid cells are too small for it.
    let places: [WorkPlace]
    let perform: (EventAction, DayItem) -> Void
    /// Reminders with a time sit between the events by time (build 5E).
    let ticks: ReminderTicks
    let openReminder: (ReminderItem) -> Void
    let tickReminder: (ReminderItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // "Fri, 20 Nov" as in the mockup and the Day title, whatever the region's order.
                Text("\(box.day.formatted(.dateTime.weekday(.abbreviated))), \(box.day.formatted(.dateTime.day())) \(box.day.formatted(.dateTime.month(.abbreviated)))")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Text("Tap again to open")
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.secondary)
            }
            if !places.isEmpty {
                PlaceLine(places: places, day: box.day, size: 13)
            }
            // A scroll view only when the day does not fit: then the space
            // under a short list is plain and the month swipe works there.
            ViewThatFits(in: .vertical) {
                rows
                ScrollView { rows }
                    .scrollIndicators(.hidden)
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 4) {
            if box.isLoaded && box.items.isEmpty && box.reminders.isEmpty {
                Text("Nothing planned")
                    .font(.system(size: 15))
                    .foregroundStyle(Ink.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
            let allDay = box.items.filter(\.isAllDay)
            if !allDay.isEmpty {
                AllDayPills(items: allDay, perform: perform)
                    .id(box.day)
            }
            ForEach(MonthLine.lines(ListRow.rows(box.items), box.reminders)) { line in
                switch line {
                case .event(let row):
                    DayListRow(item: row.item, perform: perform)
                case .reminder(let reminder):
                    ReminderListRow(reminder: reminder, done: ticks.isOn(reminder.id),
                                    open: openReminder, tick: tickReminder)
                }
            }
        }
    }
}

private struct DayListRow: View {
    let item: DayItem
    let perform: (EventAction, DayItem) -> Void

    var body: some View {
        Button {
            if item.hasDetails { perform(.showDetails, item) }
        } label: {
            HStack(spacing: 10) {
                Text(item.isAllDay ? "All day" : ClockText.time(item.interval.start))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 48, alignment: .leading)
                EventBox(item: item, height: 46, style: .phoneList)
                    .frame(height: 46)
            }
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            EventMenuItems(item: item) { action in perform(action, item) }
        }
    }
}

/// The day's all-day events as one row of pills, "All day" where the other
/// rows show their time (mockup S10oMonthAllDay). "+N" shows the rest, one
/// under another, until another day is picked.
private struct AllDayPills: View {
    let items: [DayItem]
    let perform: (EventAction, DayItem) -> Void
    @State private var unfolded = false

    /// Pills before "+N": two fit the list's width with room to read them.
    private static let fit = 2

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("All day")
                .font(.system(size: 13))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 48, minHeight: 30, alignment: .leading)
            if unfolded || items.count <= Self.fit {
                VStack(alignment: .leading, spacing: 0) {
                    if unfolded {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in pill(item) }
                    } else {
                        HStack(spacing: 5) {
                            ForEach(Array(items.enumerated()), id: \.offset) { _, item in pill(item) }
                        }
                    }
                }
            } else {
                HStack(spacing: 5) {
                    ForEach(Array(items.prefix(Self.fit).enumerated()), id: \.offset) { _, item in pill(item) }
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { unfolded = true }
                    } label: {
                        MoreChip(count: items.count - Self.fit, size: 13)
                            .frame(minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func pill(_ item: DayItem) -> some View {
        Button {
            if item.hasDetails { perform(.showDetails, item) }
        } label: {
            AllDayChip(item: item, size: 13)
                .frame(minHeight: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            EventMenuItems(item: item) { action in perform(action, item) }
        }
    }
}

/// One event of the list, with an id that stays with the event.
private struct ListRow: Identifiable {
    let id: String
    let item: DayItem

    /// Every event of a day in list order. All-day events come first, as in Calendar.
    static func rows(_ items: [DayItem]) -> [ListRow] {
        var seen: [String: Int] = [:]
        let ordered = items.filter(\.isAllDay) + items.filter { !$0.isAllDay }
        return ordered.map { item in
            let base = GridEntry.key(for: item)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            return ListRow(id: count == 0 ? base : "\(base)#\(count)", item: item)
        }
    }
}

/// A line of the Month list: an event or a reminder (build 5E), by time;
/// at the same time the event comes first. All-day events are not lines:
/// they stand above, as pills.
private enum MonthLine: Identifiable {
    case event(ListRow)
    case reminder(ReminderItem)

    var id: String {
        switch self {
        case .event(let row): return row.id
        case .reminder(let reminder): return "reminder|\(reminder.id)"
        }
    }

    static func lines(_ rows: [ListRow], _ reminders: [ReminderItem]) -> [MonthLine] {
        var timed = rows.filter { !$0.item.isAllDay }
        var rest = reminders.sorted { $0.due < $1.due }
        var merged: [MonthLine] = []
        while !timed.isEmpty || !rest.isEmpty {
            if let row = timed.first, rest.first.map({ row.item.interval.start <= $0.due }) ?? true {
                merged.append(.event(row))
                timed.removeFirst()
            } else {
                merged.append(.reminder(rest.removeFirst()))
            }
        }
        return merged
    }
}
