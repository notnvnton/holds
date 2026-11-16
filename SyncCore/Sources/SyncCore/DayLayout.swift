import Foundation

/// A timed item with its place in a day grid.
public struct PlacedItem: Identifiable, Equatable, Sendable {
    public let id: Int
    public let item: DayItem
    /// Zero-based column inside its group of overlapping items.
    public let column: Int
    /// How many columns its group needs; the item gets 1/columns of the width.
    public let columns: Int
}

/// Lays out a day like a calendar's day view: items that overlap in time sit
/// side by side, everything else uses the full width. All-day items are left
/// out; they are shown separately.
public enum DayLayout {

    public static func place(_ items: [DayItem]) -> [PlacedItem] {
        let timed = items
            .filter { !$0.isAllDay }
            .sorted { a, b in
                if a.interval.start != b.interval.start { return a.interval.start < b.interval.start }
                if a.interval.end != b.interval.end { return a.interval.end > b.interval.end }
                return a.title < b.title
            }

        var result: [PlacedItem] = []
        var group: [(item: DayItem, column: Int)] = []
        var columnEnds: [Date] = []
        var groupEnd = Date.distantPast

        func closeGroup() {
            let columns = max(columnEnds.count, 1)
            for entry in group {
                result.append(PlacedItem(id: result.count, item: entry.item, column: entry.column, columns: columns))
            }
            group = []
            columnEnds = []
            groupEnd = .distantPast
        }

        for item in timed {
            if !group.isEmpty && item.interval.start >= groupEnd {
                closeGroup()
            }
            if let free = columnEnds.firstIndex(where: { $0 <= item.interval.start }) {
                columnEnds[free] = item.interval.end
                group.append((item: item, column: free))
            } else {
                columnEnds.append(item.interval.end)
                group.append((item: item, column: columnEnds.count - 1))
            }
            groupEnd = max(groupEnd, item.interval.end)
        }
        closeGroup()
        return result
    }
}
