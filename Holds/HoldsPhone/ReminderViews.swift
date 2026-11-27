import HoldsUI
import SwiftUI
import SyncCore

// Stage 5, build 5E: reminders with a time in My day, after the mockup
// "iPhone v2 · Reminders in My day", approved 2026-11-27 22:46. A slim row
// with a circle, no block; a tap opens its own sheet with Mark as done.
// Build 5F, mockup "Tap the circle", agreed 2026-11-27 23:09: the circle
// itself ticks the reminder in Day, Month and the sheet; 3 Days, too
// narrow, keeps a tap for the sheet.

enum ReminderLook {
    /// Height of the row in the Day and 3 Days grid.
    static let chipHeight: CGFloat = 22
    static let text = HoldsPalette.rgb(235, 235, 245, 0.92)
    static let secondary = HoldsPalette.rgb(235, 235, 245, 0.62)
    static let circle = HoldsPalette.rgb(235, 235, 245, 0.78)
    static let fill = Color.white.opacity(0.06)
    static let edge = Color.white.opacity(0.14)
    /// From the row's left edge: the circle sits at 8 to 20 pt, and its tap
    /// reaches 44 pt wide around it, so up to 36 pt into the row.
    static let tickZone: CGFloat = 36

    /// 3 Days: narrower columns, smaller text, no time, and no tick on the circle.
    static func isCompact(dayWidth: CGFloat) -> Bool {
        dayWidth < 160
    }

    /// Where a reminder sits in a page of the grid: at its time, across its day.
    static func rect(for reminder: ReminderItem, dayStart: Date, dayIndex: Int, dayWidth: CGFloat,
                     metrics: GridMetrics) -> CGRect {
        let hours = reminder.due.timeIntervalSince(dayStart) / 3600
        let y = min(max(CGFloat(hours) * metrics.hourHeight, 0), metrics.dayHeight - chipHeight) + 0.5
        let x = metrics.labelWidth + metrics.gap + CGFloat(dayIndex) * dayWidth
        return CGRect(x: x, y: y, width: max(dayWidth - 2, 10), height: chipHeight)
    }

    /// "Today, 11:00", "Tomorrow, 09:00", or "Fri, 28 Nov, 09:00".
    static func dueLine(_ due: Date) -> String {
        let calendar = Calendar.current
        let time = ClockText.time(due)
        if calendar.isDateInToday(due) { return "Today, \(time)" }
        if calendar.isDateInTomorrow(due) { return "Tomorrow, \(time)" }
        let day = "\(due.formatted(.dateTime.weekday(.abbreviated))), \(due.formatted(.dateTime.day())) \(due.formatted(.dateTime.month(.abbreviated)))"
        return "\(day), \(time)"
    }
}

/// The circle of a reminder, or a sage check once it is ticked: the same
/// symbol size as the circle, so nothing moves.
struct TickMark: View {
    let done: Bool
    /// The symbol's font size: 10 in 3 Days, 12 in Day and Month, 22 in the sheet.
    let size: CGFloat
    private static let ink = HoldsPalette.rgb(14, 15, 17)

    var body: some View {
        Image(systemName: done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: size, weight: .medium))
            .symbolRenderingMode(.palette)
            .foregroundStyle(done ? Self.ink : ReminderLook.circle, Tone.sage)
            .contentTransition(.symbolEffect(.replace))
            .animation(.easeOut(duration: 0.15), value: done)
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .tint(Tone.link)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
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
