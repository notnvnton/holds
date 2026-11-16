import EventKit
import Foundation
import SyncCore

public enum BridgeError: Error, CustomStringConvertible {
    case calendarNotFound(String)
    case targetIsAlsoSource
    case targetNotWritable(String)

    public var description: String {
        switch self {
        case .calendarNotFound(let id): return "Calendar not found: \(id)"
        case .targetIsAlsoSource: return "The target calendar cannot also be a source."
        case .targetNotWritable(let title): return "Calendar is read-only: \(title)"
        }
    }
}

/// What the calendars look like right now, in the shape the planner needs.
public struct Snapshot {
    public var sources: [SourceEvent]
    public var target: [TargetEvent]
    public var targetTitle: String
    /// Live EventKit objects for target events, keyed by `TargetEvent.id`.
    var handles: [String: EKEvent]
}

public struct ApplyResult {
    public var created = 0
    public var deleted = 0
    public var renamed = 0
    /// Things the bridge refused to do, with the reason.
    public var skipped: [String] = []
}

/// The only place that talks to EventKit. It turns calendar events into
/// SyncCore values and carries out a plan. All decisions stay in SyncCore.
public final class CalendarBridge {

    public let store: EKEventStore

    public init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    public func requestAccess() async -> Bool {
        do { return try await store.requestFullAccessToEvents() } catch { return false }
    }

    /// Asks the system to pull fresh data from the calendar servers.
    /// The system decides when and whether it actually does.
    public func refresh() {
        store.refreshSourcesIfNecessary()
    }

    public func calendars() -> [EKCalendar] {
        store.calendars(for: .event).sorted {
            ($0.source.title, $0.title) < ($1.source.title, $1.title)
        }
    }

    public func calendar(id: String) throws -> EKCalendar {
        guard let found = store.calendar(withIdentifier: id) else {
            throw BridgeError.calendarNotFound(id)
        }
        return found
    }

    public func snapshot(sourceIDs: [String], targetID: String, from: Date, to: Date) throws -> Snapshot {
        guard !sourceIDs.contains(targetID) else { throw BridgeError.targetIsAlsoSource }
        let targetCalendar = try calendar(id: targetID)

        var sources: [SourceEvent] = []
        for sourceID in sourceIDs {
            let sourceCalendar = try calendar(id: sourceID)
            let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [sourceCalendar])
            for event in store.events(matching: predicate) {
                sources.append(SourceEvent(
                    sourceID: sourceID,
                    interval: Interval(start: event.startDate, end: event.endDate),
                    title: event.title ?? "",
                    isAllDay: event.isAllDay,
                    isFree: event.availability == .free,
                    isDeclined: Self.isDeclinedByMe(event),
                    hasHoldsMarker: Marker(notes: event.notes) != nil
                ))
            }
        }

        var target: [TargetEvent] = []
        var handles: [String: EKEvent] = [:]
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [targetCalendar])
        for event in store.events(matching: predicate) {
            // eventIdentifier is shared by all occurrences of a series, so the
            // start time is added to keep every handle unique.
            let base = event.eventIdentifier ?? UUID().uuidString
            let id = "\(base)|\(Int(event.startDate.timeIntervalSinceReferenceDate))"
            handles[id] = event
            target.append(TargetEvent(
                id: id,
                interval: Interval(start: event.startDate, end: event.endDate),
                title: event.title ?? "",
                notes: event.notes,
                isAllDay: event.isAllDay
            ))
        }

        return Snapshot(sources: sources, target: target, targetTitle: targetCalendar.title, handles: handles)
    }

    /// Carries out a plan. Before deleting or renaming anything it checks again
    /// that the event sits in the target calendar and carries the Holds marker.
    public func apply(_ plan: SyncPlan, snapshot: Snapshot, targetID: String, blockTitle: String) throws -> ApplyResult {
        let targetCalendar = try calendar(id: targetID)
        guard targetCalendar.allowsContentModifications else {
            throw BridgeError.targetNotWritable(targetCalendar.title)
        }
        var result = ApplyResult()

        func ownBlock(_ id: String) -> EKEvent? {
            guard let event = snapshot.handles[id] else {
                result.skipped.append("no handle for \(id)")
                return nil
            }
            guard event.calendar?.calendarIdentifier == targetID else {
                result.skipped.append("not in target calendar: \(id)")
                return nil
            }
            guard Marker(notes: event.notes) != nil else {
                result.skipped.append("no Holds marker: \(id)")
                return nil
            }
            return event
        }

        for id in plan.deleteIDs {
            guard let event = ownBlock(id) else { continue }
            try store.remove(event, span: .thisEvent, commit: false)
            result.deleted += 1
        }

        for id in plan.renameIDs {
            guard let event = ownBlock(id) else { continue }
            event.title = blockTitle
            try store.save(event, span: .thisEvent, commit: false)
            result.renamed += 1
        }

        for block in plan.create {
            let event = EKEvent(eventStore: store)
            event.calendar = targetCalendar
            event.title = block.title
            event.startDate = block.interval.start
            event.endDate = block.interval.end
            event.notes = block.notes
            event.availability = .busy
            try store.save(event, span: .thisEvent, commit: false)
            result.created += 1
        }

        try store.commit()
        return result
    }

    static func isDeclinedByMe(_ event: EKEvent) -> Bool {
        guard let attendees = event.attendees else { return false }
        return attendees.contains { $0.isCurrentUser && $0.participantStatus == .declined }
    }
}
