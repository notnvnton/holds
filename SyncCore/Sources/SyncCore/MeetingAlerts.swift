import Foundation

/// One notification before a work meeting, ready for the system.
public struct MeetingAlert: Equatable, Sendable {
    /// Stays the same when the meeting moves, so the new time takes the
    /// place of the old one.
    public let id: String
    /// The meeting's own id at Google, to find it again after a tap.
    public let eventID: String
    public let title: String
    /// "10:00 to 11:00".
    public let text: String
    public let start: Date
    public let fireAt: Date

    public init(id: String, eventID: String, title: String, text: String, start: Date, fireAt: Date) {
        self.id = id
        self.eventID = eventID
        self.title = title
        self.text = text
        self.start = start
        self.fireAt = fireAt
    }
}

/// Which notifications Holds keeps with the system for the work meetings only
/// Google knows about. On every other device Calendar already notifies.
public enum MeetingAlerts {

    /// The system keeps 64 waiting notifications per app and may drop the
    /// nearest ones when it gets more, so Holds never hands over more itself.
    public static let limit = 64

    public static let idPrefix = "holds.meeting|"

    /// A work meeting with the times Google would remind about it.
    public struct Meeting: Equatable, Sendable {
        /// The id a screen knows the meeting by (`TargetEvent.id`).
        public let id: String
        public let eventID: String
        public let title: String
        public let start: Date
        public let end: Date
        /// Minutes before the start.
        public let minutes: [Int]
        public let isDeclined: Bool

        public init(id: String, eventID: String, title: String, start: Date, end: Date, minutes: [Int],
                    isDeclined: Bool = false) {
            self.id = id
            self.eventID = eventID
            self.title = title
            self.start = start
            self.end = end
            self.minutes = minutes
            self.isDeclined = isDeclined
        }
    }

    /// The nearest notifications still to come. `answers` are the ones given
    /// in Holds that the last read does not have yet.
    public static func plan(_ meetings: [Meeting], answers: [String: MyAnswer] = [:], now: Date = Date(),
                            limit: Int = MeetingAlerts.limit, text: (Date, Date) -> String) -> [MeetingAlert] {
        var due: [(meeting: Meeting, minutes: Int, fireAt: Date)] = []
        for meeting in meetings {
            let isDeclined = answers[meeting.id].map { $0 == .notGoing } ?? meeting.isDeclined
            guard !isDeclined else { continue }
            for minutes in Set(meeting.minutes) where minutes >= 0 {
                let fireAt = meeting.start.addingTimeInterval(-Double(minutes) * 60)
                if fireAt > now { due.append((meeting, minutes, fireAt)) }
            }
        }
        due.sort { ($0.fireAt, $0.meeting.start, $0.meeting.eventID) < ($1.fireAt, $1.meeting.start, $1.meeting.eventID) }
        return due.prefix(max(0, limit)).map { one in
            MeetingAlert(id: "\(idPrefix)\(one.meeting.eventID)|\(one.minutes)", eventID: one.meeting.eventID,
                         title: one.meeting.title.isEmpty ? "(No title)" : one.meeting.title,
                         text: text(one.meeting.start, one.meeting.end), start: one.meeting.start, fireAt: one.fireAt)
        }
    }

    public struct Changes: Equatable, Sendable {
        public let remove: [String]
        public let add: [MeetingAlert]
    }

    /// Only what differs from what the system already holds: most reads of
    /// Google change nothing, and then nothing is written.
    public static func changes(waiting: [MeetingAlert], wanted: [MeetingAlert]) -> Changes {
        let held = Dictionary(waiting.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(wanted.map(\.id))
        return Changes(remove: held.keys.filter { !kept.contains($0) }.sorted(),
                       add: wanted.filter { held[$0.id] != $0 })
    }
}
