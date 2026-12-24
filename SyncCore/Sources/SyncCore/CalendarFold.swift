import Foundation

/// The list of personal calendars in Settings: the ticked ones, and the rest
/// behind one row. While Settings is open no calendar changes its place, so a
/// tap never moves the row under the finger.
public struct CalendarFold: Equatable, Sendable {
    public struct Rows: Equatable, Sendable {
        /// What is on screen now, in order.
        public let shown: [String]
        /// How many wait behind the row.
        public let hidden: Int
        /// False: the whole list is short enough, or nothing is ticked yet.
        public let hasRow: Bool
    }

    public private(set) var isOpen = false
    /// Calendars that keep their place at the top until Settings closes.
    private var kept: Set<String> = []

    public init() {}

    public func rows(_ ids: [String], ticked: Set<String>) -> Rows {
        let top = isOpen ? kept : kept.union(ticked)
        let front = ids.filter { top.contains($0) }
        let rest = ids.filter { !top.contains($0) }
        // A row that hides one or two calendars saves no space.
        let hasRow = !front.isEmpty && rest.count > 2
        let hides = hasRow && !isOpen
        return Rows(shown: hides ? front : front + rest, hidden: hides ? rest.count : 0, hasRow: hasRow)
    }

    public mutating func toggle(ticked: Set<String>) {
        kept.formUnion(ticked)
        isOpen.toggle()
    }

    /// Call before a calendar is ticked or unticked.
    public mutating func hold(_ ids: [String], ticked: Set<String>) {
        guard !isOpen else { return }
        // The whole list is on screen: the first tick must not fold it away.
        let whole = !rows(ids, ticked: ticked).hasRow
        kept.formUnion(ticked)
        if whole { isOpen = true }
    }

    public static func title(hidden: Int) -> String {
        hidden > 0 ? "\(hidden) more calendars" : "Show fewer"
    }
}
