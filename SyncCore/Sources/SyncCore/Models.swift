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
/// What the day view needs to move a personal event. Set only when moving is
/// allowed: a writable calendar, a timed event, nobody invited, not a block.
public struct MoveInfo: Equatable, Sendable {
    public let eventID: String
    public let calendarID: String
    /// Exact start and end of this occurrence, before rounding to the minute.
    public let occurrenceStart: Date
    public let occurrenceEnd: Date
    public let isRecurring: Bool
    /// One occurrence of a series that was changed on its own, for example
    /// moved to another day. The system then no longer reports it as
    /// repeating, but it still belongs to the series (EKEvent.isDetached).
    public let isDetached: Bool

    public init(eventID: String, calendarID: String, occurrenceStart: Date, occurrenceEnd: Date, isRecurring: Bool,
                isDetached: Bool = false) {
        self.eventID = eventID
        self.calendarID = calendarID
        self.occurrenceStart = occurrenceStart
        self.occurrenceEnd = occurrenceEnd
        self.isRecurring = isRecurring
        self.isDetached = isDetached
    }
}

/// Where one occurrence of an event lives, to open it again on this device:
/// any event, movable or not, personal or work. Valid only on this device and
/// only until the calendars sync again; never used by the sync logic.
public struct EventRef: Hashable, Sendable {
    public let calendarID: String
    public let eventID: String
    /// Exact start of this occurrence, before rounding to the minute.
    public let occurrenceStart: Date

    public init(calendarID: String, eventID: String, occurrenceStart: Date) {
        self.calendarID = calendarID
        self.eventID = eventID
        self.occurrenceStart = occurrenceStart
    }
}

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
    /// Present when the person may move this event from the day view.
    public var move: MoveInfo?
    /// Present when the event can be opened on this device.
    public var ref: EventRef?

    public init(
        sourceID: String,
        interval: Interval,
        title: String,
        isAllDay: Bool = false,
        isFree: Bool = false,
        isDeclined: Bool = false,
        hasHoldsMarker: Bool = false,
        move: MoveInfo? = nil,
        ref: EventRef? = nil
    ) {
        self.sourceID = sourceID
        self.interval = interval
        self.title = title
        self.isAllDay = isAllDay
        self.isFree = isFree
        self.isDeclined = isDeclined
        self.hasHoldsMarker = hasHoldsMarker
        self.move = move
        self.ref = ref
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
    /// Present when the event can be opened on this device.
    public var ref: EventRef?
    /// Build 10A.2: the person's answer when someone else invited them.
    /// nil for a meeting they organize or one without guests.
    public var myAnswer: MyAnswer?
    /// The iCalendar UID, without a changed occurrence's suffix: the same
    /// meeting on the device and at Google has the same one.
    public var externalID: String?

    public init(id: String, interval: Interval, title: String, notes: String? = nil, isAllDay: Bool = false,
                ref: EventRef? = nil, myAnswer: MyAnswer? = nil, externalID: String? = nil) {
        self.externalID = externalID
        self.id = id
        self.interval = interval
        self.title = title
        self.notes = notes
        self.isAllDay = isAllDay
        self.ref = ref
        self.myAnswer = myAnswer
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
    /// Sources the person removed (build 6V.2). Their blocks go at once, on
    /// any device, without the brake and without a second read: the removal
    /// was asked for, not a calendar that failed to load.
    public var removedSourceIDs: Set<String>

    public init(
        blockTitle: String = "Busy 🔒",
        visibleSourceIDs: Set<String>,
        windowStart: Date,
        windowEnd: Date,
        skipAllDay: Bool = true,
        skipFree: Bool = true,
        skipDeclined: Bool = true,
        massDeleteLimit: Double = 0.5,
        massDeleteMinimum: Int = 5,
        removedSourceIDs: Set<String> = []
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
        self.removedSourceIDs = removedSourceIDs
    }
}
