import Foundation

public enum BlockStatus: Equatable, Sendable {
    /// Colleagues see a placeholder at this time.
    case blocked
    /// Should be blocked, but the block is not in the work calendar yet.
    case pending
    /// Left unblocked on purpose by a skip rule (all-day, free, declined).
    case notBlocked
    /// This device has no work calendar: a plan like any other, with nothing
    /// to say about its block.
    case plain
}

/// One row of the "My day" list.
public struct DayItem: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case personal(BlockStatus)
        case work
    }

    public let kind: Kind
    public let title: String
    public let interval: Interval
    public let isAllDay: Bool
    /// Set for personal plans the person may move from the day view.
    public let move: MoveInfo?
    /// The calendar's own id for the event, to open it in Apple Calendar.
    /// Set for work meetings; personal plans carry it in `move`.
    public let eventID: String?
    /// Where to find this occurrence to show it: set for every event read from
    /// the calendars, also the ones Holds may not move.
    public let ref: EventRef?
    /// Build 10A.2: set for a work meeting someone else invited the person to.
    public let myAnswer: MyAnswer?

    public init(kind: Kind, title: String, interval: Interval, isAllDay: Bool, move: MoveInfo? = nil,
                eventID: String? = nil, ref: EventRef? = nil, myAnswer: MyAnswer? = nil) {
        self.myAnswer = myAnswer
        self.kind = kind
        self.title = title
        self.interval = interval
        self.isAllDay = isAllDay
        self.move = move
        self.eventID = eventID ?? move?.eventID
        self.ref = ref ?? move.map {
            EventRef(calendarID: $0.calendarID, eventID: $0.eventID, occurrenceStart: $0.occurrenceStart)
        }
    }
}

/// Builds the merged day: each personal plan once, with the state of its
/// block folded in, and work meetings in the same list. Blocks themselves
/// are never shown as rows.
public enum DayModel {

    public static func items(
        sources: [SourceEvent],
        target: [TargetEvent],
        settings: SyncSettings,
        from: Date,
        to: Date,
        answers: [String: MyAnswer] = [:],
        extraBlocks: Set<Interval> = [],
        hasWorkCalendar: Bool = true
    ) -> [DayItem] {

        let personal = sources.filter {
            settings.visibleSourceIDs.contains($0.sourceID)
                && !$0.hasHoldsMarker
                && $0.interval.overlaps(start: from, end: to)
        }
        let personalIntervals = Set(personal.map { $0.interval })

        // Blocks the signed-in account already has, before the device's
        // calendar catches up: the plan shows as blocked at once.
        var blockIntervals = extraBlocks
        var meetingIntervals = Set<Interval>()
        var rows: [DayItem] = []

        for event in hasWorkCalendar ? target : [] {
            guard event.interval.overlaps(start: from, end: to) else { continue }
            if Marker(notes: event.notes) != nil {
                blockIntervals.insert(event.interval)
                continue
            }
            // A placeholder made by another tool (same title, same slot as a
            // personal plan) is folded in like one of our own blocks.
            if event.title == settings.blockTitle && personalIntervals.contains(event.interval) {
                blockIntervals.insert(event.interval)
                continue
            }
            if !event.isAllDay {
                meetingIntervals.insert(event.interval)
            }
            // An answer just sent from Holds wins until the calendar catches up.
            let answer = event.myAnswer.map { answers[event.id] ?? $0 }
            rows.append(DayItem(kind: .work, title: event.title, interval: event.interval, isAllDay: event.isAllDay,
                                eventID: event.id, ref: event.ref, myAnswer: answer))
        }

        for event in personal {
            let status: BlockStatus
            if !hasWorkCalendar {
                status = .plain
            } else if blockIntervals.contains(event.interval) || meetingIntervals.contains(event.interval) {
                status = .blocked
            } else if SyncPlanner.passesRules(event, settings) {
                status = .pending
            } else {
                status = .notBlocked
            }
            rows.append(DayItem(
                kind: .personal(status), title: event.title, interval: event.interval,
                isAllDay: event.isAllDay, move: event.move, ref: event.ref))
        }

        return rows.sorted { a, b in
            if a.interval != b.interval { return a.interval < b.interval }
            return a.title < b.title
        }
    }
}
