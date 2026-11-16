import Foundation

/// A stretch of time, rounded down to whole minutes so that the same slot
/// compares equal no matter which server or device reported it.
public struct Interval: Hashable, Comparable, Sendable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.start = Interval.floorToMinute(start)
        self.end = Interval.floorToMinute(end)
    }

    public var isEmpty: Bool { end <= start }

    public func overlaps(start windowStart: Date, end windowEnd: Date) -> Bool {
        end > windowStart && start < windowEnd
    }

    static func floorToMinute(_ date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 60).rounded(.down) * 60)
    }

    public static func < (lhs: Interval, rhs: Interval) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.end < rhs.end
    }
}

/// One occurrence of an event in a personal calendar. Recurring series arrive
/// already expanded, one value per occurrence.
public struct SourceEvent: Sendable {
    /// Stable ID of the source calendar, taken from settings. No spaces, no colons.
    public var sourceID: String
    public var interval: Interval
    /// Used only by the day view on this device. Never written anywhere.
    public var title: String
    public var isAllDay: Bool
    public var isFree: Bool
    public var isDeclined: Bool
    /// True if the event itself is a Holds block. Such events are never mirrored.
    public var hasHoldsMarker: Bool

    public init(
        sourceID: String,
        interval: Interval,
        title: String,
        isAllDay: Bool = false,
        isFree: Bool = false,
        isDeclined: Bool = false,
        hasHoldsMarker: Bool = false
    ) {
        self.sourceID = sourceID
        self.interval = interval
        self.title = title
        self.isAllDay = isAllDay
        self.isFree = isFree
        self.isDeclined = isDeclined
        self.hasHoldsMarker = hasHoldsMarker
    }
}

/// An event that currently exists in the work calendar.
public struct TargetEvent: Sendable {
    /// Device-local handle used to rename or delete the event.
    public var id: String
    public var interval: Interval
    public var title: String
    public var notes: String?
    public var isAllDay: Bool

    public init(id: String, interval: Interval, title: String, notes: String? = nil, isAllDay: Bool = false) {
        self.id = id
        self.interval = interval
        self.title = title
        self.notes = notes
        self.isAllDay = isAllDay
    }
}

public struct SyncSettings: Sendable {
    public var blockTitle: String
    /// Source calendars this device can read right now. Blocks that belong to
    /// any other source are never deleted from this device.
    public var visibleSourceIDs: Set<String>
    public var windowStart: Date
    public var windowEnd: Date
    public var skipAllDay: Bool
    public var skipFree: Bool
    public var skipDeclined: Bool
    /// Deleting more than this share of our blocks in one pass is held back.
    public var massDeleteLimit: Double
    /// The mass-delete brake only applies from this many deletions up.
    public var massDeleteMinimum: Int

    public init(
        blockTitle: String = "Busy 🔒",
        visibleSourceIDs: Set<String>,
        windowStart: Date,
        windowEnd: Date,
        skipAllDay: Bool = true,
        skipFree: Bool = true,
        skipDeclined: Bool = true,
        massDeleteLimit: Double = 0.5,
        massDeleteMinimum: Int = 5
    ) {
        self.blockTitle = blockTitle
        self.visibleSourceIDs = visibleSourceIDs
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.skipAllDay = skipAllDay
        self.skipFree = skipFree
        self.skipDeclined = skipDeclined
        self.massDeleteLimit = massDeleteLimit
        self.massDeleteMinimum = massDeleteMinimum
    }
}
