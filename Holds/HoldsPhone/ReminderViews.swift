import HoldsUI
import SwiftUI
import SyncCore

// Stage 5, build 5E: reminders with a time in My day, after the mockup
// "iPhone v2 · Reminders in My day", approved 2026-11-27 22:46. A slim row
// with a circle, no block; a tap opens its own sheet with Mark as done.
// Build 5F, mockup "Tap the circle", agreed 2026-11-27 23:09: the circle
// itself ticks the reminder in Day, Month and the sheet; 3 Days, too
// narrow, keeps a tap for the sheet.
// Build 6D.2, mockup S6d2Reminders ("yes" Anton 2026-11-28 14:03): "+N" and
// "2 reminders" unfold the list of the whole group (`ReminderFoldPanel`),
// where the circle ticks and the title opens the sheet; a soft glow lights
// the circle while the finger is on it (`DayPageController`).

enum ReminderLook {
    /// Height of the row in the Day and 3 Days grid.
    static let chipHeight: CGFloat = 22
    // Build 6D: with their light twins, as on the Mac (mockup S6dLight).
    static let text = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.92), light: HoldsPalette.rgb(28, 28, 30))
    static let secondary = Ink.secondary
    static let circle = HoldsPalette.adaptive(dark: HoldsPalette.rgb(235, 235, 245, 0.78), light: HoldsPalette.rgb(60, 60, 67, 0.72))
    static let fill = HoldsPalette.adaptive(dark: Color.white.opacity(0.06), light: Color.black.opacity(0.04))
    static let edge = HoldsPalette.adaptive(dark: Color.white.opacity(0.14), light: Color.black.opacity(0.12))
    /// From the row's left edge: the circle sits at 8 to 20 pt, and its tap
    /// reaches 44 pt wide around it, so up to 36 pt into the row.
    static let tickZone: CGFloat = 36

    /// 3 Days: narrower columns, smaller text, no time, and no tick on the circle.
    static func isCompact(dayWidth: CGFloat) -> Bool {
        dayWidth < 160
    }

    /// The menu and the drag name a reminder by this before its id (6L).
    static let liftPrefix = "rem|"

    /// A reminder's row at a time of a day, across the whole column: where
    /// it lands while dragged (build 6L).
    static func rect(due: Date, dayStart: Date, dayIndex: Int, dayWidth: CGFloat, metrics: GridMetrics) -> CGRect {
        let y = min(max(CGFloat(due.timeIntervalSince(dayStart) / 3600) * metrics.hourHeight, 0),
                    metrics.dayHeight - chipHeight) + 0.5
        let left = metrics.labelWidth + metrics.gap + CGFloat(dayIndex) * dayWidth
        return CGRect(x: left, y: y, width: max(dayWidth - 2, 10), height: chipHeight)
    }

    /// The narrowest column for reminders side by side (build 6D.1).
    static let minColumn: CGFloat = 80

    /// Where a day's reminders sit in a page of the grid, in time order: at
    /// their time, across the day, side by side when they share a time, and
    /// "+N" where more share it than fit (`ReminderStack`, as on the Mac).
    static func layout(_ day: [ReminderItem], dayStart: Date, dayIndex: Int, dayWidth: CGFloat,
                       metrics: GridMetrics, events: [GridEntry] = []) -> (rows: [ReminderPlacement], more: [ReminderMore]) {
        let width = max(dayWidth - 2, 10)
        let left = metrics.labelWidth + metrics.gap + CGFloat(dayIndex) * dayWidth
        func frame(_ column: Int, _ columns: Int, _ top: CGFloat) -> CGRect {
            let slot = width / CGFloat(columns)
            return CGRect(x: left + slot * CGFloat(column), y: top, width: slot - (column < columns - 1 ? 2 : 0),
                          height: chipHeight)
        }
        // Build 6P: a reminder that meets an event stands beside it
        // (`DayShare`); the rest share the day among themselves, as before.
        let slots = metrics.share(entries: events, reminderDues: day.map(\.due), rowHeight: chipHeight,
                                  dayStart: dayStart).reminders
        let ys = day.map { metrics.reminderTop($0.due, dayStart: dayStart, rowHeight: chipHeight) }
        let apart = day.indices.filter { slots[$0] == nil }
        let apartYs = apart.map { ys[$0] }
        let stack = ReminderStack.layout(apartYs, rowHeight: chipHeight, maxColumns: Int(width / minColumn))
        var placed: [(index: Int, rect: CGRect)] = stack.places.map { (apart[$0.index], frame($0.column, $0.columns, $0.top)) }
        for index in day.indices {
            if let slot = slots[index] { placed.append((index, frame(slot.column, slot.columns, ys[index]))) }
        }
        let rows = placed.sorted { $0.index < $1.index }.map { ReminderPlacement(reminder: day[$0.index], rect: $0.rect) }
        let more = stack.more.map { item -> ReminderMore in
            // Build 6D.2: the whole group, for the list that unfolds.
            let group = ReminderStack.group(at: item.top, in: apartYs, rowHeight: chipHeight) ?? 0..<0
            return ReminderMore(id: "\(dayIndex)|\(item.top)", text: ReminderStack.moreText(item),
                                rect: frame(item.column, item.columns, item.top),
                                reminders: group.map { day[apart[$0]] },
                                groupRect: CGRect(x: left, y: item.top, width: width, height: chipHeight))
        }
        return (rows, more)
    }

    /// "Today, 11:00", "Tomorrow, 09:00", or "Fri, 28 Nov, 09:00". Shared
    /// with the Mac's card since build 6D.2.
    static func dueLine(_ due: Date) -> String {
        ReminderText.due(due)
    }

    /// Build 6D.2: the circle's centre in a row of the grid (Day), for the
    /// glow. The circle has a fixed frame (`TickMark`), 8 from the edge.
    static func circleCenter(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + 8 + (12 + 2) / 2, y: rect.midY)
    }
}

/// A reminder and its frame in the grid (build 6D.1).
struct ReminderPlacement {
    let reminder: ReminderItem
    let rect: CGRect
}

/// The "+N" at the end of a group of reminders at one time.
struct ReminderMore: Identifiable {
    let id: String
    let text: String
    let rect: CGRect
    /// Build 6D.2: every reminder of the group, shown or not, in time order.
    var reminders: [ReminderItem] = []
    /// The group's row across its day: where the list unfolds.
    var groupRect: CGRect = .zero
}

/// "+8" or "10 reminders" at the end of a group at one time (build 6D.1).
struct ReminderMoreChip: View {
    let text: String
    let compact: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        // A small arrow: it unfolds (build 6D.2).
        HStack(spacing: 3) {
            Text(text)
                .font(.system(size: compact ? 11.5 : 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Image(systemName: "chevron.down")
                .font(.system(size: compact ? 8 : 9, weight: .bold))
        }
        .foregroundStyle(ReminderLook.secondary)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(ReminderLook.fill))
        .overlay(shape.strokeBorder(ReminderLook.edge, lineWidth: 0.5))
    }
}

/// The circle of a reminder, or a sage check once it is ticked: the same
/// symbol size as the circle, so nothing moves.
struct TickMark: View {
    let done: Bool
    /// The symbol's font size: 10 in 3 Days, 12 in Day and Month, 22 in the sheet.
    let size: CGFloat
    private static let ink = HoldsPalette.adaptive(dark: HoldsPalette.rgb(14, 15, 17), light: .white)

    var body: some View {
        // Build 6D.2: a shape, not the SF Symbol, so the circle sits exactly
        // on its frame's centre and the glow on it (`TickCircle`, as on the Mac).
        TickCircle(done: done, size: size, ring: ReminderLook.circle, fill: Tone.sage, check: Self.ink)
            .frame(width: size + 2, height: size + 2)
    }
}

/// Build 6D.2: the list of every reminder at one time, unfolded from "+N"
/// or "2 reminders" (mockup S6d2Reminders, 4). Drawn only: the page's one tap
/// recogniser works out the row from the point, as for the grid, because
/// SwiftUI buttons never fired inside the pager (build V0). The page grows
/// it down from the chip and folds it.
struct ReminderFoldPanel: View {
    let box: DayBox
    let ids: [String]
    let due: Date
    let ticks: ReminderTicks

    static let pad: CGFloat = 4
    static let head: CGFloat = 40
    static let row: CGFloat = 44
    static let rowsTop: CGFloat = pad + head + 0.5
    static let rowPadding: CGFloat = 10
    static let circleSize: CGFloat = 20
    static let width: CGFloat = 250
    /// The circle and 44 points around it tick the reminder.
    static let tickZone: CGFloat = pad + 44

    static func height(rows: Int) -> CGFloat {
        rowsTop + row * CGFloat(rows) + pad
    }

    /// The circle's centre in the panel, for the glow.
    static func circleCenter(row index: Int) -> CGPoint {
        CGPoint(x: pad + rowPadding + (circleSize + 2) / 2, y: rowsTop + row * CGFloat(index) + row / 2)
    }

    static func reminders(in box: DayBox, ids: [String]) -> [ReminderItem] {
        box.reminders.filter { ids.contains($0.id) }
    }

    var body: some View {
        let list = Self.reminders(in: box, ids: ids)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(ReminderText.groupHead(due, count: list.count))
                    .font(.system(size: 14, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ReminderLook.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ReminderLook.secondary)
            }
            .padding(.horizontal, Self.rowPadding)
            .frame(height: Self.head)
            Rectangle()
                .fill(ReminderLook.edge)
                .frame(height: 0.5)
                .padding(.horizontal, Self.rowPadding)
            ForEach(list) { reminder in
                let done = ticks.isOn(reminder.id)
                HStack(spacing: 10) {
                    TickMark(done: done, size: Self.circleSize)
                    Text(reminder.title)
                        .font(.system(size: 15))
                        .foregroundStyle(done ? ReminderLook.secondary : ReminderLook.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ReminderLook.secondary.opacity(0.7))
                }
                .padding(.horizontal, Self.rowPadding)
                .frame(height: Self.row)
            }
        }
        .padding(.horizontal, Self.pad)
        .padding(.top, Self.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The reminder in the grid: circle, title, and its time when there is room.
/// With `tick` the circle is its own button, 44 pt wide; in the grid the
/// pager's tap handles it instead.
struct ReminderChip: View {
    let reminder: ReminderItem
    /// 3 Days: narrower columns, smaller text, no time.
    let compact: Bool
    var done = false
    var tick: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        HStack(spacing: compact ? 4 : 6) {
            circle
            Text(reminder.title)
                .font(.system(size: compact ? 11.5 : 13.5, weight: .medium))
                .foregroundStyle(done ? ReminderLook.secondary : ReminderLook.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            if !compact {
                Text(ClockText.time(reminder.due))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(ReminderLook.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, compact ? 5 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(shape.fill(ReminderLook.fill))
        .overlay(shape.strokeBorder(ReminderLook.edge, lineWidth: 0.5))
    }

    @ViewBuilder private var circle: some View {
        let mark = TickMark(done: done, size: compact ? 10 : 12)
        if let tick {
            // The tap reaches 44 pt wide and 34 tall around the circle; as an
            // overlay it leaves the row's layout as it was.
            mark.overlay {
                Button(action: tick) {
                    Color.clear
                        .frame(width: 44, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
            }
        } else {
            mark
        }
    }
}

/// The reminder in the Month list: time on the left, a slim row on the right.
/// The circle ticks it; the rest of the row opens its sheet (build 5F).
struct ReminderListRow: View {
    let reminder: ReminderItem
    let done: Bool
    let open: (ReminderItem) -> Void
    let tick: (ReminderItem) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(ClockText.time(reminder.due))
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(ReminderLook.secondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 48, alignment: .leading)
            ReminderChip(reminder: reminder, compact: false, done: done, tick: { tick(reminder) })
                .frame(height: 30)
        }
        .frame(minHeight: 34)
        .contentShape(Rectangle())
        .onTapGesture { open(reminder) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reminder: \(reminder.title), \(ClockText.time(reminder.due))")
        .accessibilityValue(done ? "Done" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(reminder) }
        .accessibilityAction(named: done ? "Mark as not done" : "Mark as done") { tick(reminder) }
    }
}

/// A tap on a reminder: title, when, which list, and Mark as done.
struct ReminderSheet: View {
    let model: PhoneModel
    let reminder: ReminderItem
    @Environment(\.dismiss) private var dismiss

    private var done: Bool {
        model.dayStore.ticks.isOn(reminder.id)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section) {
                    HStack(spacing: 10) {
                        // Ticks it, closing the sheet after 0.6 s (build 5F).
                        TickMark(done: done, size: 22)
                            .overlay {
                                Button {
                                    model.tickReminder(reminder)
                                } label: {
                                    Color.clear
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(done ? "Mark as not done" : "Mark as done")
                            }
                        Text(reminder.title)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(done ? ReminderLook.secondary : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    GroupCard(note: "Only you see reminders. Holds never blocks time for them.") {
                        SheetRow(title: "Due", value: ReminderLook.dueLine(reminder.due))
                        RowDivider()
                        SheetRow(title: "List", value: reminder.listTitle)
                    }
                }
                .padding(.horizontal, Space.screen)
                .padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button {
                    model.completeReminder(reminder)
                } label: {
                    Label("Mark as done", systemImage: "checkmark.circle")
                }
                .buttonStyle(SagePrimaryButtonStyle())
                .padding(.horizontal, Space.screen)
                .padding(.top, 12)
                .padding(.bottom, 10)
            }
            .background(HoldsBackground())
            .navigationTitle("Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SheetCloseButton { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SheetRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 17))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 17))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.card)
        .frame(height: Space.rowHeight)
    }
}
