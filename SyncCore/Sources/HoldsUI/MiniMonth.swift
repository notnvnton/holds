import SwiftUI

/// A small month like the one in Apple Calendar's side panel: today filled,
/// the day on screen outlined, a dot under days with personal plans. A click
/// picks a day. Weeks start on the calendar's first weekday.
public struct MiniMonth: View {
    let month: Date
    let selected: Date
    let marked: Set<Date>
    let calendar: Calendar
    let onPick: (Date) -> Void
    let onShift: (Int) -> Void
    /// Diameter of a day's circle: 22 on the Mac, larger for a finger.
    /// The row height and the number follow it.
    let cellSize: CGFloat

    public init(month: Date, selected: Date, marked: Set<Date>, calendar: Calendar = .current,
                cellSize: CGFloat = 22,
                onPick: @escaping (Date) -> Void, onShift: @escaping (Int) -> Void) {
        self.cellSize = cellSize
        self.month = month
        self.selected = selected
        self.marked = marked
        self.calendar = calendar
        self.onPick = onPick
        self.onShift = onShift
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Button { onShift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .accessibilityLabel("Previous month")
                Button { onShift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 18, height: 18).contentShape(Rectangle())
                }
                .accessibilityLabel("Next month")
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)

            Grid(horizontalSpacing: 0, verticalSpacing: 3) {
                GridRow {
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 2)
                    }
                }
                ForEach(0..<6, id: \.self) { row in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            let day = days[row * 7 + column]
                            DayCell(
                                day: day,
                                inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                                isToday: calendar.isDateInToday(day),
                                isSelected: calendar.isDate(day, inSameDayAs: selected),
                                isMarked: marked.contains(day),
                                number: calendar.component(.day, from: day),
                                size: cellSize
                            ) { onPick(day) }
                        }
                    }
                }
            }
        }
    }

    /// Short weekday names, starting on the calendar's first weekday.
    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// 42 days from the start of the week that holds the 1st.
    private var days: [Date] {
        let start = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let weekday = calendar.component(.weekday, from: start)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        let first = calendar.date(byAdding: .day, value: -offset, to: start) ?? start
        return (0..<42).map { calendar.date(byAdding: .day, value: $0, to: first) ?? first }
    }
}

private struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let isMarked: Bool
    let number: Int
    let size: CGFloat
    let onPick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onPick) {
            // The circle and the dot each have their own space inside the
            // cell, so a selected day never covers its neighbours.
            VStack(spacing: 2) {
                Text("\(number)")
                    .font(.system(size: size / 2, weight: inMonth ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Color.white : (inMonth ? Color.primary : Color.secondary.opacity(0.6)))
                    .frame(width: size, height: size)
                    .background {
                        if isToday {
                            Circle().fill(LinearGradient(
                                colors: [HoldsPalette.rgb(111, 168, 153), HoldsPalette.rgb(84, 138, 125)],
                                startPoint: .top, endPoint: .bottom))
                        } else if isSelected {
                            Circle().strokeBorder(HoldsPalette.rgb(111, 168, 153), lineWidth: 1.5)
                        } else if hovering {
                            Circle().fill(Color.primary.opacity(0.07))
                        }
                    }
                Circle()
                    .fill(HoldsPalette.rgb(125, 176, 164))
                    .frame(width: 4, height: 4)
                    .opacity(isMarked && inMonth ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: size + 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).day().month(.wide)))
    }
}
