import EventKit
import Foundation
import SyncCore

public enum BridgeError: Error, CustomStringConvertible {
    case calendarNotFound(String)
    case targetIsAlsoSource
    case targetNotWritable(String)
    /// Build 6R: a write failed part of the way. What was done before it is
    /// saved, so the store never keeps half a plan waiting for the next save.
    case partlyApplied(ApplyResult, String)

    public var description: String {
        switch self {
        case .calendarNotFound(let id): return "Calendar not found: \(id)"
        case .targetIsAlsoSource: return "The target calendar cannot also be a source."
        case .targetNotWritable(let title): return "Calendar is read-only: \(title)"
        case .partlyApplied(let done, let error):
            return "\(error). Done before it: created \(done.created), deleted \(done.deleted), renamed \(done.renamed)"
        }
    }
}

/// What the calendars look like right now, in the shape the planner needs.
public struct Snapshot {
    public var sources: [SourceEvent]
    public var target: [TargetEvent]
    public var targetTitle: String
    /// Build 10A.3a: the iCalendar UID of every event in the work calendar
    /// (calendarItemExternalIdentifier without "/RID=…"). Google's iCalUID is
    /// the same value (probe 2026-11-29), so Holds can tell whether the device
    /// and the Google sign-in show the same calendar.
    public var targetExternalIDs: Set<String> = []
    /// Build 1.0.1 (6S): Holds blocks that could still ring (`BlockAlarm`),
    /// keyed like `TargetEvent.id`.
    public var loudBlockIDs: Set<String> = []
    /// Review 2026-12-02, 1: the silent alarm was only tried on Google, which
    /// the device reaches over CalDAV. Exchange and local calendars never get it.
    public var canSilence = false
    /// Live EventKit objects for target events, keyed by `TargetEvent.id`.
    var handles: [String: EKEvent]
}

public enum MoveError: Error, CustomStringConvertible {
    case notFound
    case notAllowed

    public var description: String {
        switch self {
        case .notFound: return "The plan changed or was deleted in the meantime. Nothing was moved."
        case .notAllowed: return "Holds can't move this plan."
        }
    }
}

/// Calendar access as the app needs to tell it apart. Only `full` lets Holds
/// read events; `writeOnly` lets it add events but never see them.
public enum CalendarAccess: Equatable, Sendable {
    case notDetermined, full, writeOnly, denied, restricted
}

public struct ApplyResult: Sendable {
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

    /// Where calendar access stands right now, without asking the person.
    /// iPhone reads this first and asks only from a button in onboarding.
    public static var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .notDetermined: return .notDetermined
        case .fullAccess: return .full
        case .writeOnly: return .writeOnly
        case .restricted: return .restricted
        case .denied: return .denied
        default: return .denied
        }
    }

    /// Shows the system prompt if it has not been answered yet, then reports
    /// the result. After a refusal iOS shows no prompt again; only Settings
    /// can change it.
    public func requestFullAccess() async -> CalendarAccess {
        _ = try? await store.requestFullAccessToEvents()
        return Self.access
    }

    /// Remove all blocks: deletes every event with the Holds marker in the
    /// target calendar between `from` and `to`, whoever placed it. Returns how
    /// many were deleted. `countBlocks` gives the number for the question
    /// shown before.
    public func removeAllBlocks(targetID: String, from: Date, to: Date) throws -> Int {
        let snapshot = try snapshot(sourceIDs: [], targetID: targetID, from: from, to: to)
        let plan = SyncPlanner.removeAll(target: snapshot.target)
        guard !plan.isEmpty else { return 0 }
        let result = try apply(plan, snapshot: snapshot, targetID: targetID, blockTitle: "")
        return result.deleted
    }

    public func countBlocks(targetID: String, from: Date, to: Date) throws -> Int {
        let snapshot = try snapshot(sourceIDs: [], targetID: targetID, from: from, to: to)
        return SyncPlanner.removeAll(target: snapshot.target).deleteIDs.count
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

    /// `keys` turns a calendar id into the key of its source, which goes into
    /// `SourceEvent.sourceID` and so into the marker (build 6V). A calendar
    /// without a key keeps its own id, as before.
    /// `targetID` nil: this device has no copy of the work calendar. The
    /// target comes back empty and must not be planned against.
    public func snapshot(sourceIDs: [String], keys: [String: String] = [:], targetID: String?, from: Date,
                         to: Date) throws -> Snapshot {
        if let targetID, sourceIDs.contains(targetID) { throw BridgeError.targetIsAlsoSource }
        let work = try targetID.map { (id: $0, calendar: try calendar(id: $0)) }

        var sources: [SourceEvent] = []
        for sourceID in sourceIDs {
            let sourceCalendar = try calendar(id: sourceID)
            let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [sourceCalendar])
            for event in store.events(matching: predicate) {
                let isBlock = Marker(notes: event.notes) != nil
                // Build 6R: only a block Holds could have written is skipped
                // as a block; an invitation carrying the text still counts.
                let isHoldsBlock = Self.marker(of: event) != nil
                let canMove = sourceCalendar.allowsContentModifications
                    && !event.isAllDay
                    && !event.hasAttendees
                    && !isBlock
                var move: MoveInfo?
                if canMove, let eventID = event.eventIdentifier {
                    move = MoveInfo(
                        eventID: eventID,
                        calendarID: sourceID,
                        occurrenceStart: event.startDate,
                        occurrenceEnd: event.endDate,
                        isRecurring: event.hasRecurrenceRules,
                        isDetached: event.isDetached
                    )
                }
                sources.append(SourceEvent(
                    sourceID: keys[sourceID] ?? sourceID,
                    interval: Interval(start: event.startDate, end: event.endDate),
                    title: event.title ?? "",
                    isAllDay: event.isAllDay,
                    isFree: event.availability == .free,
                    isDeclined: Self.isDeclinedByMe(event),
                    hasHoldsMarker: isHoldsBlock,
                    move: move,
                    ref: event.eventIdentifier.map {
                        EventRef(calendarID: sourceID, eventID: $0, occurrenceStart: event.startDate)
                    }
                ))
            }
        }

        guard let work else {
            return Snapshot(sources: sources, target: [], targetTitle: "", handles: [:])
        }
        let targetCalendar = work.calendar

        var target: [TargetEvent] = []
        var handles: [String: EKEvent] = [:]
        var externalIDs = Set<String>()
        var loud = Set<String>()
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [targetCalendar])
        for event in store.events(matching: predicate) {
            // eventIdentifier is shared by all occurrences of a series, so the
            // start time is added to keep every handle unique.
            let base = event.eventIdentifier ?? UUID().uuidString
            let id = "\(base)|\(Int(event.startDate.timeIntervalSinceReferenceDate))"
            handles[id] = event
            if let external = event.calendarItemExternalIdentifier, !external.isEmpty {
                externalIDs.insert(Self.baseUID(external))
            }
            if Self.marker(of: event) != nil,
               BlockAlarm.needsSilencing((event.alarms ?? []).map { BlockAlarm.Seen(absoluteDate: $0.absoluteDate) }) {
                loud.insert(id)
            }
            target.append(TargetEvent(
                id: id,
                interval: Interval(start: event.startDate, end: event.endDate),
                title: event.title ?? "",
                // Build 6R: an event Holds could not have written keeps no
                // notes here, so nothing downstream reads a copied marker.
                notes: Self.marker(of: event) != nil ? event.notes : nil,
                isAllDay: event.isAllDay,
                ref: event.eventIdentifier.map {
                    EventRef(calendarID: work.id, eventID: $0, occurrenceStart: event.startDate)
                },
                myAnswer: Self.myAnswer(event),
                externalID: event.calendarItemExternalIdentifier.map { Self.baseUID($0) }
            ))
        }

        return Snapshot(sources: sources, target: target, targetTitle: targetCalendar.title,
                        targetExternalIDs: externalIDs, loudBlockIDs: loud,
                        canSilence: targetCalendar.source?.sourceType == .calDAV,
                        handles: handles)
    }

    /// Carries out a plan. Before deleting or renaming anything it checks again
    /// that the event sits in the target calendar and carries the Holds marker.
    /// `silentBlocks`: new and renamed blocks get the silent alarm (build 1.0.1,
    /// only for a calendar where blocks were seen ringing).
    public func apply(_ plan: SyncPlan, snapshot: Snapshot, targetID: String, blockTitle: String,
                      silentBlocks: Bool = false) throws -> ApplyResult {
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
            guard Self.marker(of: event) != nil else {
                result.skipped.append("no Holds marker: \(id)")
                return nil
            }
            return event
        }

        do {
            for id in plan.deleteIDs {
                guard let event = ownBlock(id) else { continue }
                try store.remove(event, span: .thisEvent, commit: false)
                result.deleted += 1
            }

            for id in plan.renameIDs {
                guard let event = ownBlock(id) else { continue }
                event.title = blockTitle
                // 6S: a rename must keep the block silent, or Google puts the
                // calendar's default reminder back (probe B, 2026-11-30).
                if silentBlocks { event.alarms = [Self.silentAlarm()] }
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
                if silentBlocks { event.alarms = [Self.silentAlarm()] }
                try store.save(event, span: .thisEvent, commit: false)
                result.created += 1
            }

            try store.commit()
        } catch {
            // Build 6R: save the checked part now. Left uncommitted, it would
            // be saved by whatever commits next, a moved plan for example.
            try? store.commit()
            throw BridgeError.partlyApplied(result, "\(error)")
        }
        return result
    }

    /// Build 1.0.1 (6S): gives the listed blocks the silent alarm instead of
    /// the one they have. Only blocks of this read, in the target calendar,
    /// with the Holds marker (the same check as deleting). Returns how many.
    public func silence(_ ids: [String], snapshot: Snapshot, targetID: String) throws -> Int {
        let targetCalendar = try calendar(id: targetID)
        guard targetCalendar.allowsContentModifications else {
            throw BridgeError.targetNotWritable(targetCalendar.title)
        }
        var done = ApplyResult()
        do {
            for id in ids {
                guard let event = snapshot.handles[id], event.calendar?.calendarIdentifier == targetID,
                      Self.marker(of: event) != nil else { continue }
                event.alarms = [Self.silentAlarm()]
                try store.save(event, span: .thisEvent, commit: false)
                done.renamed += 1
            }
            try store.commit()
        } catch {
            try? store.commit()
            throw BridgeError.partlyApplied(ApplyResult(), "\(error). Silenced before it: \(done.renamed)")
        }
        return done.renamed
    }

    /// One alarm on a date long gone: Google keeps the block without reminders.
    static func silentAlarm() -> EKAlarm {
        EKAlarm(absoluteDate: BlockAlarm.silentDate)
    }

    /// Build 6R: the marker of an event Holds could have written: single,
    /// without guests (`Marker.ofBlock`).
    static func marker(of event: EKEvent) -> Marker? {
        Marker.ofBlock(notes: event.notes, hasAttendees: event.hasAttendees, isRecurring: event.hasRecurrenceRules)
    }

    /// The occurrence the person tapped, to show it in the system's event
    /// screens. Unlike moving, any event qualifies. nil if it is gone or has
    /// moved since the day was read.
    public func event(for ref: EventRef) -> EKEvent? {
        guard let calendar = try? calendar(id: ref.calendarID) else { return nil }
        let predicate = store.predicateForEvents(
            withStart: ref.occurrenceStart.addingTimeInterval(-60),
            end: ref.occurrenceStart.addingTimeInterval(61),
            calendars: [calendar]
        )
        return store.events(matching: predicate).first { event in
            event.eventIdentifier == ref.eventID
                && abs(event.startDate.timeIntervalSince(ref.occurrenceStart)) < 1
        }
    }

    /// Finds the occurrence the person saw. Fails if it is no longer exactly
    /// there, or if it is not a plan Holds may change.
    private func occurrence(_ info: MoveInfo) throws -> EKEvent {
        let calendar = try calendar(id: info.calendarID)
        let predicate = store.predicateForEvents(
            withStart: info.occurrenceStart.addingTimeInterval(-60),
            end: info.occurrenceStart.addingTimeInterval(61),
            calendars: [calendar]
        )
        let match = store.events(matching: predicate).first { event in
            event.eventIdentifier == info.eventID
                && abs(event.startDate.timeIntervalSince(info.occurrenceStart)) < 1
                && abs(event.endDate.timeIntervalSince(info.occurrenceEnd)) < 1
        }
        guard let event = match else { throw MoveError.notFound }
        guard calendar.allowsContentModifications, !event.isAllDay, !event.hasAttendees,
              Marker(notes: event.notes) == nil else { throw MoveError.notAllowed }
        return event
    }

    /// Moves one personal event, keeping its length.
    public func moveEvent(_ info: MoveInfo, to newStart: Date, futureEvents: Bool) throws {
        let event = try occurrence(info)
        let duration = event.endDate.timeIntervalSince(event.startDate)
        event.startDate = newStart
        event.endDate = newStart.addingTimeInterval(duration)
        try store.save(event, span: futureEvents ? .futureEvents : .thisEvent, commit: true)
    }

    /// Renames and retimes one personal event, or this one and every later one.
    /// With `calendarID`, a single plan also moves to that calendar; a
    /// repeating plan never does (not verified what EventKit does with one
    /// occurrence in another calendar, decision 2026-11-25).
    public func updateEvent(_ info: MoveInfo, title: String, start: Date, end: Date, futureEvents: Bool,
                            calendarID: String? = nil) throws {
        let event = try occurrence(info)
        if let calendarID, calendarID != info.calendarID {
            let newCalendar = try calendar(id: calendarID)
            guard newCalendar.allowsContentModifications, !event.hasRecurrenceRules, !info.isDetached else {
                throw MoveError.notAllowed
            }
            event.calendar = newCalendar
        }
        event.title = title
        event.startDate = start
        event.endDate = end
        try store.save(event, span: futureEvents ? .futureEvents : .thisEvent, commit: true)
    }

    /// Deletes one personal event, or this one and every later one in a series.
    public func deleteEvent(_ info: MoveInfo, futureEvents: Bool) throws {
        let event = try occurrence(info)
        try store.remove(event, span: futureEvents ? .futureEvents : .thisEvent, commit: true)
    }

    /// Creates a plain personal event: no invitees, no alerts beyond the
    /// calendar's defaults.
    public func createEvent(title: String, start: Date, end: Date, calendarID: String) throws {
        let calendar = try calendar(id: calendarID)
        guard calendar.allowsContentModifications else { throw MoveError.notAllowed }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = end
        try store.save(event, span: .thisEvent, commit: true)
    }

    /// Build 10A.2: the person's own answer to a meeting someone else
    /// organizes. nil when they organize it, when it has no guests, or when
    /// the calendar does not say which guest they are.
    static func myAnswer(_ event: EKEvent) -> MyAnswer? {
        guard event.hasAttendees, !(event.organizer?.isCurrentUser ?? false),
              let me = event.attendees?.first(where: { $0.isCurrentUser }) else { return nil }
        switch me.participantStatus {
        case .pending: return .notAnswered
        case .tentative: return .maybe
        case .accepted: return .going
        case .declined: return .notGoing
        default: return nil
        }
    }

    /// A changed occurrence of a series carries "/RID=…" after the UID on the
    /// Mac (probe 2026-11-29); the series UID is the part before it.
    static func baseUID(_ external: String) -> String {
        guard let range = external.range(of: "/RID=") else { return external }
        return String(external[..<range.lowerBound])
    }

    static func isDeclinedByMe(_ event: EKEvent) -> Bool {
        guard let attendees = event.attendees else { return false }
        return attendees.contains { $0.isCurrentUser && $0.participantStatus == .declined }
    }
}
