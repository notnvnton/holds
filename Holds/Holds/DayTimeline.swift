import SwiftUI
import SyncCore

/// A one-day grid like a calendar's day view. Each personal plan appears once,
/// with its block shown as a status rather than as a second event.
struct DayTimeline: View {
    let model: AppModel

    private let hourHeight: CGFloat = 36
    private let labelWidth: CGFloat = 38
    private let gap: CGFloat = 4

    var body: some View {
        let allDay = model.dayItems.filter(\.isAllDay)
        let placed = DayLayout.place(model.dayItems)

        VStack(alignment: .leading, spacing: 6) {
            if !allDay.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(allDay.enumerated()), id: \.offset) { _, item in
                            AllDayChip(item: item)
                        }
                    }
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        hourGrid
                        GeometryReader { geometry in
                            let width = geometry.size.width - labelWidth - gap
                            ForEach(placed) { entry in
                                let box = rect(for: entry, width: width)
                                EventBox(item: entry.item, height: box.height)
                                    .frame(width: box.width, height: box.height)
                                    .offset(x: box.minX, y: box.minY)
                            }
                            if model.isShowingToday {
                                NowLine(dayStart: model.selectedDay, hourHeight: hourHeight, leading: labelWidth + gap - 4)
                            }
                        }
                    }
                    .frame(height: hourHeight * 24)
                }
                .frame(height: 340)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                .onAppear { proxy.scrollTo(firstHour, anchor: .top) }
                .onChange(of: model.selectedDay) { proxy.scrollTo(firstHour, anchor: .top) }
            }
        }
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: gap) {
                    Text(String(format: "%02d:00", hour))
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .trailing)
                        .offset(y: -6)
                    VStack(spacing: 0) {
                        Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: hourHeight)
                .id(hour)
            }
        }
    }

    /// Today: an hour before now. Another day: an hour before the first plan, or 08:00.
    private var firstHour: Int {
        let calendar = Calendar.current
        if model.isShowingToday {
            return max(calendar.component(.hour, from: Date()) - 1, 0)
        }
        if let first = model.dayItems.first(where: { !$0.isAllDay }) {
            let start = max(first.interval.start, model.selectedDay)
            return max(calendar.component(.hour, from: start) - 1, 0)
        }
        return 8
    }

    private func rect(for entry: PlacedItem, width: CGFloat) -> CGRect {
        let dayStart = model.selectedDay
        let dayLength: TimeInterval = 24 * 3600
        let start = max(entry.item.interval.start.timeIntervalSince(dayStart), 0)
        let end = min(entry.item.interval.end.timeIntervalSince(dayStart), dayLength)
        let y = CGFloat(start / 3600) * hourHeight
        let height = max(CGFloat((end - start) / 3600) * hourHeight - 2, 16)
        let columnWidth = width / CGFloat(entry.columns)
        let x = labelWidth + gap + columnWidth * CGFloat(entry.column)
        return CGRect(x: x, y: y + 1, width: max(columnWidth - 2, 10), height: height)
    }
}

private struct NowLine: View {
    let dayStart: Date
    let hourHeight: CGFloat
    let leading: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let y = CGFloat(context.date.timeIntervalSince(dayStart) / 3600) * hourHeight
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.red).frame(height: 1.5)
                Circle().fill(Color.red).frame(width: 7, height: 7).offset(x: -3)
            }
            .padding(.leading, leading)
            .offset(y: y - 1)
        }
    }
}

/// Colors and wording for each kind of row.
private struct ItemStyle {
    let tint: Color
    let filled: Bool
    let dashed: Bool
    let symbol: String?
    let symbolColor: Color?
    let caption: String

    init(_ kind: DayItem.Kind) {
        switch kind {
        case .work:
            self.init(tint: .blue, filled: true, dashed: false, symbol: nil, symbolColor: nil, caption: "Work")
        case .personal(.blocked):
            self.init(tint: .teal, filled: true, dashed: false, symbol: "lock.fill", symbolColor: nil, caption: "Blocked at work")
        case .personal(.pending):
            self.init(tint: .teal, filled: false, dashed: true, symbol: "clock", symbolColor: .orange, caption: "Not blocked yet")
        case .personal(.notBlocked):
            self.init(tint: .gray, filled: true, dashed: false, symbol: "minus.circle", symbolColor: nil, caption: "Not blocked by a rule")
        }
    }

    private init(tint: Color, filled: Bool, dashed: Bool, symbol: String?, symbolColor: Color?, caption: String) {
        self.tint = tint
        self.filled = filled
        self.dashed = dashed
        self.symbol = symbol
        self.symbolColor = symbolColor
        self.caption = caption
    }
}

private struct EventBox: View {
    let item: DayItem
    let height: CGFloat

    var body: some View {
        let style = ItemStyle(item.kind)
        let title = item.title.isEmpty ? "(No title)" : item.title
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                if let symbol = style.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(style.symbolColor ?? style.tint)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            if height >= 32 {
                Text(style.caption)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(style.filled ? style.tint.opacity(0.22) : Color.clear)
        .overlay(alignment: .leading) {
            if style.filled {
                Rectangle().fill(style.tint).frame(width: 3)
            }
        }
        .overlay {
            if style.dashed {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(style.tint, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .help(helpText(title, style))
    }

    private func helpText(_ title: String, _ style: ItemStyle) -> String {
        let start = item.interval.start.formatted(date: .omitted, time: .shortened)
        let end = item.interval.end.formatted(date: .omitted, time: .shortened)
        return "\(title), \(start) to \(end). \(style.caption)."
    }
}

private struct AllDayChip: View {
    let item: DayItem

    var body: some View {
        let style = ItemStyle(item.kind)
        Text(item.title.isEmpty ? "(No title)" : item.title)
            .font(.system(size: 10.5, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(style.tint.opacity(0.18), in: Capsule())
            .help("All day. \(style.caption).")
    }
}
