import Foundation

/// The work meetings a screen shows. With the Google sign-in reading the
/// same work calendar, Google is fresher than the device's copy, which can
/// trail by up to 15 minutes. Inside the stretch Google was read for, every
/// meeting Google has comes from Google. A device meeting whose UID Google
/// does not have at all stays: it may have just been made on this device
/// and not be at Google yet. One deleted at Google stays as long as the
/// device still has it, as before the sign-in. Outside that stretch the
/// device's stay.
public enum WorkMeetings {

    /// How a meeting read from Google starts its id, so a screen knows to
    /// ask Google for its card when the device has no copy.
    public static let idPrefix = "google:"

    /// A read older than this gives way to the device's copy, which trails
    /// Google by up to 15 minutes: while Holds is paused, or between passes
    /// an hour apart, the device is the fresher of the two.
    public static let maxAge: TimeInterval = 20 * 60

    /// How long a read stays on screen when the device has no copy of the
    /// work calendar: nothing fresher can take its place, so the last known
    /// day is better than an empty one.
    public static let aloneMaxAge: TimeInterval = 24 * 3600

    /// How long a read's working locations stay on screen. The device has
    /// none of its own to fall back on, and a day's place rarely changes:
    /// the worst case is yesterday's word until Holds reads Google again.
    public static let placesMaxAge: TimeInterval = 24 * 3600

    /// One read of the work calendar from Google, as the screens draw it.
    public struct Read: Sendable {
        public let start: Date
        public let end: Date
        /// When Google answered, not when the screens were last told.
        public let readAt: Date
        public let events: [TargetEvent]
        /// Where the person works, for the row above each day.
        public let places: [WorkPlace]

        public init(start: Date, end: Date, readAt: Date = Date(), events: [TargetEvent], places: [WorkPlace] = []) {
            self.start = start
            self.end = end
            self.readAt = readAt
            self.events = events
            self.places = places
        }

        /// The places, for a day after the read; none after that.
        public func freshPlaces(now: Date = Date()) -> [WorkPlace] {
            now.timeIntervalSince(readAt) <= WorkMeetings.placesMaxAge ? places : []
        }
    }

    /// A meeting from Google that the device already has keeps the device's
    /// id and handle, so its card, its answers and "Edit in work calendar"
    /// work as before. Found by the iCalendar UID and the start.
    public static func merge(device: [TargetEvent], google: Read?, now: Date = Date(),
                             maxAge: TimeInterval = WorkMeetings.maxAge) -> [TargetEvent] {
        guard let google, now.timeIntervalSince(google.readAt) <= maxAge else { return device }
        let atGoogle = Set(google.events.compactMap(\.externalID).filter { !$0.isEmpty })
        let kept = device.filter { event in
            guard event.interval.overlaps(start: google.start, end: google.end) else { return true }
            // Without a UID nothing tells it apart from Google's copy.
            guard let uid = event.externalID, !uid.isEmpty else { return false }
            return !atGoogle.contains(uid)
        }
        var copies: [Key: TargetEvent] = [:]
        for event in device {
            guard let uid = event.externalID, !uid.isEmpty else { continue }
            let key = Key(uid: uid, start: event.interval.start)
            if copies[key] == nil { copies[key] = event }
        }
        let fresh = google.events.map { event -> TargetEvent in
            guard let uid = event.externalID, !uid.isEmpty,
                  let copy = copies[Key(uid: uid, start: event.interval.start)] else { return event }
            var joined = event
            joined.id = copy.id
            joined.ref = copy.ref
            return joined
        }
        return kept + fresh
    }

    /// When the blocks of a read are. A device without the work calendar
    /// uses them to keep showing a plan as blocked after the read itself is
    /// too old for its meetings.
    public static func blockIntervals(_ read: Read?, now: Date = Date()) -> Set<Interval> {
        guard let read, now.timeIntervalSince(read.readAt) <= aloneMaxAge else { return [] }
        return Set(read.events.filter { Marker(notes: $0.notes) != nil }.map(\.interval))
    }

    private struct Key: Hashable {
        let uid: String
        let start: Date
    }
}

/// Google's meetings for today and tomorrow, left by the app for the widget.
/// The widget has no Google sign-in of its own and reads only the device's
/// calendar; with these it draws the same day as the app. Titles only, as
/// the widget's own snapshot already holds.
public struct StoredMeetings: Codable, Equatable, Sendable {
    public struct Meeting: Codable, Equatable, Sendable {
        let id: String
        let start: Date
        let end: Date
        let title: String
        let notes: String?
        let isAllDay: Bool
        let answer: String?
        let externalID: String?
    }

    public let readAt: Date
    public let start: Date
    public let end: Date
    let meetings: [Meeting]
    /// Missing in a file left by an older Holds.
    let places: [WorkPlace]?

    /// The part of a read inside `from`..`to`; nil when they don't overlap.
    public init?(_ read: WorkMeetings.Read, from: Date, to: Date) {
        let start = max(read.start, from)
        let end = min(read.end, to)
        guard start < end else { return nil }
        self.readAt = read.readAt
        self.start = start
        self.end = end
        meetings = read.events.filter { $0.interval.overlaps(start: start, end: end) }.map {
            Meeting(id: $0.id, start: $0.interval.start, end: $0.interval.end, title: $0.title, notes: $0.notes,
                    isAllDay: $0.isAllDay, answer: $0.myAnswer?.rawValue, externalID: $0.externalID)
        }
        places = read.places.filter { $0.end > start && $0.start < end }
    }

    public var read: WorkMeetings.Read {
        WorkMeetings.Read(start: start, end: end, readAt: readAt, events: meetings.map {
            TargetEvent(id: $0.id, interval: Interval(start: $0.start, end: $0.end), title: $0.title,
                        notes: $0.notes, isAllDay: $0.isAllDay, myAnswer: $0.answer.flatMap(MyAnswer.init(rawValue:)),
                        externalID: $0.externalID)
        }, places: places ?? [])
    }
}

extension DayItem {
    /// A work meeting read from Google that this device has no copy of.
    public var isGoogleOnly: Bool {
        ref == nil && (eventID?.hasPrefix(WorkMeetings.idPrefix) ?? false)
    }

    /// A card can open: the device has the event, or Google does.
    public var hasDetails: Bool { ref != nil || isGoogleOnly }
}
