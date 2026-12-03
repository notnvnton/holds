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
}

/// A read of the window: the events and how many bytes it took.
public struct WindowRead: Equatable, Sendable {
    public let events: [WindowEvent]
    public let bytes: Int
}

/// Whether the device's work calendar and the Google sign-in show the same
/// calendar, by the iCalendar UIDs both see in the window.
public enum SameCalendar: String, Sendable {
    case same = "same calendar"
    case different = "different calendar"
    case unknown = "can't tell if same calendar"
}

public enum WorkWindow {
    static let pageLimit = 4
    static let fields = "nextPageToken,items(id,etag,iCalUID,status,summary,description,start,end,recurringEventId,organizer(self),attendees(self,responseStatus),attendeesOmitted,reminders(useDefault))"

    struct Page {
        let events: [WindowEvent]
        let nextPageToken: String?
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
        let organizer: Organizer?
        let attendees: [Person]?
        let attendeesOmitted: Bool?
        let reminders: Reminders?
    }
    private struct Answer: Decodable {
        let items: [Item]?
        let nextPageToken: String?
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
            events.append(WindowEvent(
                id: id,
                iCalUID: item.iCalUID,
                start: from,
                end: to,
                isAllDay: isAllDay,
                title: item.summary ?? "",
                notes: item.description,
                hasAttendees: !attendees.isEmpty || item.attendeesOmitted == true,
                isRecurring: item.recurringEventId != nil,
                organizerIsSelf: item.organizer?.isSelf == true,
                declinedByMe: me?.responseStatus == "declined",
                etag: item.etag,
                defaultReminders: item.reminders?.useDefault == true
            ))
        }
        return Page(events: events, nextPageToken: answer.nextPageToken)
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
    public static func targets(_ events: [WindowEvent]) -> [TargetEvent] {
        events.compactMap { event in
            guard !event.declinedByMe else { return nil }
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
}

extension WindowEvent {
    var interval: Interval { Interval(start: start, end: end) }
}
