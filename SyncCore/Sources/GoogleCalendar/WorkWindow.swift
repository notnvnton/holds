import Foundation
import SyncCore

/// Build 10A.3a: one event of the work calendar as Google returns it, only
/// the fields the block logic needs. Memory only, never logged or stored.
public struct WindowEvent: Equatable, Sendable {
    public let id: String
    public let iCalUID: String?
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let title: String
    public let notes: String?
    public let hasAttendees: Bool
    public let isRecurring: Bool
    /// The account itself organizes this event (organizer.self).
    public let organizerIsSelf: Bool
    /// This account said no to it.
    public let declinedByMe: Bool
    /// Google's version of the event, sent back as If-Match on a change.
    public var etag: String? = nil
    /// The calendar's default reminder applies (reminders.useDefault).
    public var defaultReminders = false
    /// The event's own reminders on screen, in minutes before the start.
    public var popupMinutes: [Int] = []
    /// Google's kind of event: "default", "workingLocation", "outOfOffice"...
    public var eventType = "default"
    /// The series this occurrence belongs to (recurringEventId).
    public var seriesID: String? = nil
    /// This account's answer, in Google's words ("accepted", "declined"...).
    public var myResponse: String? = nil
    /// For a working location: home, an office or elsewhere, and its name.
    public var placeKind: WorkPlace.Kind? = nil
    public var placeName: String? = nil
}

/// A read of the window: the events and how many bytes it took.
public struct WindowRead: Equatable, Sendable {
    public let events: [WindowEvent]
    public let bytes: Int
    /// The calendar's default reminders on screen, in minutes before the start.
    public var defaultMinutes: [Int] = []
}

/// Whether the device's work calendar and the Google sign-in show the same
/// calendar, by the iCalendar UIDs both see in the window.
public enum SameCalendar: String, Sendable {
    case same = "same calendar"
    case different = "different calendar"
    case unknown = "can't tell if same calendar"
}

/// A calendar of this device, as far as finding the account's own needs it.
public struct DeviceCalendar: Sendable {
    public let id: String
    public let title: String
    public let externalIDs: Set<String>

    public init(id: String, title: String, externalIDs: Set<String>) {
        self.id = id
        self.title = title
        self.externalIDs = externalIDs
    }
}

/// Where the main calendar of the signed-in account is.
public enum WorkCalendarSearch: Equatable, Sendable {
    case onDevice(id: String)
    case onlyInGoogle
    case noAnswer
}

public enum WorkWindow {
    static let pageLimit = 4
    static let fields = "nextPageToken,defaultReminders(method,minutes),items(id,etag,eventType,iCalUID,status,summary,description,start,end,recurringEventId,organizer(self),attendees(self,responseStatus),attendeesOmitted,reminders(useDefault,overrides(method,minutes)),workingLocationProperties(type,officeLocation(label),customLocation(label)))"
    static let workingLocation = "workingLocation"
    /// The past read asks for working locations only: no titles of meetings.
    static let placeFields = "items(id,eventType,status,summary,start,end,workingLocationProperties(type,officeLocation(label),customLocation(label)))"

    /// Remove all blocks: only what tells a block from a meeting. No titles.
    static let blockFields = "nextPageToken,items(id,etag,status,description,start,end,recurringEventId,recurrence,organizer(self),attendees(self,responseStatus),attendeesOmitted)"

    struct Page {
        let events: [WindowEvent]
        let nextPageToken: String?
        /// nil when the answer does not say.
        var defaultMinutes: [Int]? = nil
    }

    private struct When: Decodable {
        let dateTime: String?
        let date: String?
    }
    private struct Person: Decodable {
        let isSelf: Bool?
        let responseStatus: String?
        enum CodingKeys: String, CodingKey {
            case isSelf = "self"
            case responseStatus
        }
    }
    private struct Organizer: Decodable {
        let isSelf: Bool?
        enum CodingKeys: String, CodingKey { case isSelf = "self" }
    }
    private struct Reminders: Decodable {
        let useDefault: Bool?
        let overrides: [Reminder]?
    }
    private struct Reminder: Decodable {
        let method: String?
        let minutes: Int?
    }
    private struct Label: Decodable {
        let label: String?
    }
    private struct WorkingLocation: Decodable {
        let type: String?
        let officeLocation: Label?
        let customLocation: Label?
    }
    private struct Item: Decodable {
        let id: String?
        let etag: String?
        let iCalUID: String?
        let status: String?
        let summary: String?
        let description: String?
        let start: When?
        let end: When?
        let recurringEventId: String?
        /// Only on a series itself, when Google is asked not to unfold it.
        let recurrence: [String]?
        let organizer: Organizer?
        let attendees: [Person]?
        let attendeesOmitted: Bool?
        let reminders: Reminders?
        let eventType: String?
        let workingLocationProperties: WorkingLocation?
    }
    private struct Answer: Decodable {
        let items: [Item]?
        let nextPageToken: String?
        let defaultReminders: [Reminder]?
    }

    /// One page of events.list. An answer Holds can't read fails the read.
    /// Cancelled entries and items without times are left out.
    static func page(from data: Data) throws -> Page {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            throw GoogleError.badResponse(status: 200)
        }
        var events: [WindowEvent] = []
        for item in answer.items ?? [] {
            guard item.status != "cancelled", let id = item.id, !id.isEmpty,
                  let start = item.start, let end = item.end else { continue }
            let isAllDay = start.dateTime == nil && start.date != nil
            guard let from = time(start), let to = time(end) else { continue }
            let attendees = item.attendees ?? []
            let me = attendees.first { $0.isSelf == true }
            let spot = item.eventType == workingLocation
                ? place(item.workingLocationProperties, title: item.summary) : nil
            events.append(WindowEvent(
                id: id,
                iCalUID: item.iCalUID,
                start: from,
                end: to,
                isAllDay: isAllDay,
                title: item.summary ?? "",
                notes: item.description,
                hasAttendees: !attendees.isEmpty || item.attendeesOmitted == true,
                isRecurring: item.recurringEventId != nil || item.recurrence?.isEmpty == false,
                organizerIsSelf: item.organizer?.isSelf == true,
                declinedByMe: me?.responseStatus == "declined",
                etag: item.etag,
                defaultReminders: item.reminders?.useDefault == true,
                popupMinutes: popups(item.reminders?.overrides),
                eventType: item.eventType ?? "default",
                seriesID: item.recurringEventId,
                myResponse: me?.responseStatus,
                placeKind: spot?.kind,
                placeName: spot?.name
            ))
        }
        return Page(events: events, nextPageToken: answer.nextPageToken,
                    defaultMinutes: answer.defaultReminders.map(popups))
    }

    /// Google sends the emails itself; only the ones on screen are for Holds.
    private static func popups(_ reminders: [Reminder]?) -> [Int] {
        (reminders ?? []).filter { $0.method == "popup" }.compactMap(\.minutes)
    }

    /// Google names the kind in `type`; the details sit under the field of
    /// the same name. A place with no kind Google knows is "elsewhere", by
    /// the event's title.
    private static func place(_ properties: WorkingLocation?, title: String?) -> (kind: WorkPlace.Kind, name: String) {
        switch properties?.type {
        case "homeOffice": return (.home, "")
        case "officeLocation": return (.office, cleanName(properties?.officeLocation?.label))
        case "customLocation": return (.other, cleanName(properties?.customLocation?.label ?? title))
        default:
            if let office = properties?.officeLocation { return (.office, cleanName(office.label)) }
            return (.other, cleanName(properties?.customLocation?.label ?? title))
        }
    }

    /// One short line: a name is shown in a row a few words wide.
    private static func cleanName(_ text: String?) -> String {
        let line = (text ?? "").components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(line.prefix(80))
    }

    private static func time(_ when: When) -> Date? {
        if let text = when.dateTime { return Invitation.parseTime(text) }
        if let text = when.date { return Invitation.parseDay(text) }
        return nil
    }

    /// The work calendar in the shape the planner reads, by the same rules as
    /// the device's calendar (Marker.ofBlock), plus one more for Google: a
    /// block is an event this account organizes. Every other event keeps no
    /// notes, so nothing downstream reads a copied marker. A meeting this
    /// account declined does not hold the time (Anton 2026-12-01 22:41).
    /// Nor does a working location: Google keeps it free, and a place set
    /// for part of the day would stop a plan at the same hours from getting
    /// its block.
    public static func targets(_ events: [WindowEvent]) -> [TargetEvent] {
        events.compactMap { event in
            guard !event.declinedByMe, event.eventType != workingLocation else { return nil }
            let isBlock = event.organizerIsSelf
                && Marker.ofBlock(notes: event.notes, hasAttendees: event.hasAttendees, isRecurring: event.isRecurring) != nil
            return TargetEvent(
                id: event.id,
                interval: Interval(start: event.start, end: event.end),
                title: event.title,
                notes: isBlock ? event.notes : nil,
                isAllDay: event.isAllDay
            )
        }
    }

    /// Kinds of event the grid leaves out: the working location ("Office",
    /// "Home") is drawn in the row above the day, from `places`.
    static let hiddenTypes: Set<String> = [workingLocation]

    /// The working locations, on the screens' clock like the meetings.
    public static func places(_ events: [WindowEvent]) -> [WorkPlace] {
        events.compactMap { event in
            guard event.eventType == workingLocation, let kind = event.placeKind else { return nil }
            let shown = shownInterval(event)
            return WorkPlace(kind: kind, name: event.placeName ?? "", start: shown.start, end: shown.end,
                             isAllDay: event.isAllDay)
        }
    }

    /// "all-day 22, timed 0": numbers only, for the log.
    static func placeCounts(_ events: [WindowEvent]) -> String {
        let places = events.filter { $0.eventType == workingLocation }
        let allDay = places.filter(\.isAllDay).count
        return "all-day \(allDay), timed \(places.count - allDay)"
    }

    /// The work calendar as the screens draw it: the blocks as the planner
    /// sees them, every other event without its notes, plus the person's
    /// answer and the UID that finds the device's copy. Ids have the device's
    /// shape, "<series>|<start>", so an answer for a whole series covers them.
    public static func meetings(_ events: [WindowEvent]) -> [TargetEvent] {
        events.compactMap { event in
            guard !hiddenTypes.contains(event.eventType) else { return nil }
            let isBlock = event.organizerIsSelf
                && Marker.ofBlock(notes: event.notes, hasAttendees: event.hasAttendees, isRecurring: event.isRecurring) != nil
            let invited = event.hasAttendees && !event.organizerIsSelf
            return TargetEvent(
                id: meetingID(event),
                interval: shownInterval(event),
                title: event.title,
                notes: isBlock ? event.notes : nil,
                isAllDay: event.isAllDay,
                myAnswer: invited ? event.myResponse.flatMap { MyAnswer(google: $0) } : nil,
                externalID: event.iCalUID
            )
        }
    }

    /// The meetings to notify about, with the times set in Google. All-day
    /// events, working locations and Holds' own blocks are none; a declined
    /// one is marked, so an answer changed in Holds can bring it back.
    static func alertMeetings(_ events: [WindowEvent], defaultMinutes: [Int]) -> [MeetingAlerts.Meeting] {
        events.compactMap { event in
            guard !event.isAllDay, event.eventType != workingLocation else { return nil }
            let isBlock = event.organizerIsSelf
                && Marker.ofBlock(notes: event.notes, hasAttendees: event.hasAttendees, isRecurring: event.isRecurring) != nil
            guard !isBlock else { return nil }
            return MeetingAlerts.Meeting(id: meetingID(event), eventID: event.id, title: event.title,
                                         start: event.start, end: event.end,
                                         minutes: event.defaultReminders ? defaultMinutes : event.popupMinutes,
                                         isDeclined: event.declinedByMe)
        }
    }

    /// Google gives an all-day event as dates, read as midnight UTC. The
    /// device's copy starts at local midnight; the screens use that, so the
    /// event stays on its own day and finds its copy. The planner keeps
    /// Google's times, as before.
    static func shownInterval(_ event: WindowEvent) -> Interval {
        guard event.isAllDay else { return event.interval }
        return Interval(start: localDay(event.start), end: localDay(event.end))
    }

    /// The same calendar date at local midnight.
    static func localDay(_ utcMidnight: Date, calendar: Calendar = .current) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let day = utc.dateComponents([.year, .month, .day], from: utcMidnight)
        return calendar.date(from: day) ?? utcMidnight
    }

    /// The id a screen knows the meeting by.
    static func meetingID(_ event: WindowEvent) -> String {
        "\(WorkMeetings.idPrefix)\(event.seriesID ?? event.id)|\(Int(event.start.timeIntervalSinceReferenceDate))"
    }

    /// What the list already says about a meeting, for its card until
    /// Google answers with the rest.
    static func summary(_ event: WindowEvent) -> MeetingInfo {
        let notes = event.notes.map(PlainText.fromHTML)
        let shown = shownInterval(event)
        return MeetingInfo(
            title: event.title,
            start: shown.start,
            end: shown.end,
            isAllDay: event.isAllDay,
            notes: notes?.isEmpty == false ? notes : nil,
            callTexts: event.notes.map { [$0] } ?? [],
            organizerIsSelf: event.organizerIsSelf,
            hasGuests: event.hasAttendees,
            iCalUID: event.iCalUID,
            myResponse: event.myResponse
        )
    }

    /// "default 80, workingLocation 5": how many events of each kind a read
    /// had. Numbers only, for the log.
    static func typeCounts(_ events: [WindowEvent]) -> String {
        var counts: [String: Int] = [:]
        for event in events { counts[event.eventType, default: 0] += 1 }
        guard !counts.isEmpty else { return "none" }
        return counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    }

    /// An event Holds may change or delete: a single event without guests
    /// that this account organizes, with the Holds marker, a safe id and a
    /// version to send back. The same rule as on the device, plus the organizer.
    public static func isOwnBlock(_ event: WindowEvent) -> Bool {
        event.organizerIsSelf && !event.hasAttendees && !event.isRecurring && event.etag != nil
            && Invitation.isSafeEventID(event.id)
            && Marker.ofBlock(notes: event.notes, hasAttendees: event.hasAttendees, isRecurring: event.isRecurring) != nil
    }

    /// Same calendar when most UIDs of the smaller side are on the other
    /// side too; different when almost none are. A few events (fewer than
    /// three on either side) are not enough to tell. The thresholds are a
    /// guess, to be checked against real calendars (10A.3a log).
    public static func sameCalendar(device: Set<String>, google: Set<String>) -> SameCalendar {
        let smaller = min(device.count, google.count)
        guard smaller >= 3 else { return .unknown }
        let shared = Double(device.intersection(google).count) / Double(smaller)
        if shared >= 0.8 { return .same }
        if shared <= 0.2 { return .different }
        return .unknown
    }

    /// The device's copy of the account's main calendar, or nil when there is
    /// none for certain. Google names a main calendar after its address, so
    /// the name decides between two copies and for a calendar still too empty
    /// to compare. The name never wins over events that differ.
    static func deviceCopy(among calendars: [DeviceCalendar], google: Set<String>, address: String) -> String? {
        let compared = calendars.map { ($0, sameCalendar(device: $0.externalIDs, google: google)) }
        let same = compared.filter { $0.1 == .same }.map(\.0)
        if same.count == 1 { return same[0].id }
        let pool = same.isEmpty ? compared.filter { $0.1 == .unknown }.map(\.0) : same
        let named = pool.filter { $0.title.lowercased() == address.lowercased() }
        return named.count == 1 ? named[0].id : nil
    }
}

extension WindowEvent {
    var interval: Interval { Interval(start: start, end: end) }
}
