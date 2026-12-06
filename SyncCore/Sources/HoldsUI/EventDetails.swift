import EventKit
import Foundation
import SyncCore

// Moved here from the iPhone's EventSheetView (build E) in the first build of
// stage 6, so the Mac's details card (mockup MacDetails2, 2026-11-28) reads
// the same fields in the same way: Anton, 2026-11-28, "it must be consistent".

/// Everything a details screen or card shows, read once from the event.
public struct EventDetails: Equatable {
    public let item: DayItem
    public let title: String
    public let dateLine: String
    public let calendarTitle: String
    public let accountTitle: String
    public let call: CallLink?
    public let guests: [Person]
    public let place: String?
    public let notes: String?
    /// Work meetings: who sent the invitation and my answer.
    public let invitedBy: String?
    public let myStatus: String?
    /// A personal plan Holds can't change: why, next to "Open in Calendar".
    public let lockedNote: String?
    /// Build 10A.2: the event's iCalendar UID on this device, and where this
    /// occurrence starts, to find the meeting at Google.
    public let externalID: String?
    public let start: Date
    /// Work meetings: "6 people · 4 going" (mockup S10Login3, screens 6 and 11).
    public let guestSummary: String?
    /// Guests and someone else organizes it: an invitation, if Google agrees.
    public let mayBeInvitation: Bool
    /// A repeating event: how often, in words (mockup S10hRepeatTitle).
    public let repeats: RepeatPattern?
    /// The device has the event, so Apple Calendar can open it. A meeting
    /// only Google has yet gets no button: a person without Google's app
    /// would land in a browser.
    public let canOpenInCalendar: Bool

    public struct Person: Equatable {
        public let name: String
        public let status: String

        public init(name: String, status: String) {
            self.name = name
            self.status = status
        }
    }

    public var isWork: Bool { item.kind == .work }

    public init(item: DayItem, event: EKEvent) {
        self.item = item
        let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.title = title.isEmpty ? "(No title)" : title
        let start: Date = event.startDate ?? item.interval.start
        let end: Date = event.endDate ?? item.interval.end
        let when = event.isAllDay ? "All day" : ClockText.range(start, end)
        dateLine = "\(DayText.short(start)) · \(when)"
        self.start = start
        externalID = event.calendarItemExternalIdentifier
        let everyone = event.attendees ?? []
        if item.kind == .work, !everyone.isEmpty {
            let going = everyone.filter { $0.participantStatus == .accepted }.count
            guestSummary = "\(everyone.count) \(everyone.count == 1 ? "person" : "people") · \(going) going"
        } else {
            guestSummary = nil
        }
        mayBeInvitation = event.hasAttendees && !(event.organizer?.isCurrentUser ?? false)
        repeats = RepeatPattern(event: event)
        canOpenInCalendar = true
        calendarTitle = event.calendar?.title ?? ""
        accountTitle = event.calendar.map { $0.source.title } ?? ""

        let call = CallLink.find(in: [event.url?.absoluteString, event.location, event.notes])
        self.call = call

        let others = (event.attendees ?? []).filter { !$0.isCurrentUser }
        if item.kind == .work {
            guests = []
            let organizer = event.organizer.flatMap { $0.isCurrentUser ? nil : Self.name(of: $0) }
            invitedBy = organizer
            myStatus = (event.attendees ?? []).first(where: \.isCurrentUser).map { Self.myAnswer($0.participantStatus) }
        } else {
            guests = others.map { Person(name: Self.name(of: $0), status: Self.answer($0.participantStatus)) }
            invitedBy = nil
            myStatus = nil
        }

        let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // A location that is only the call link is already in the call card.
        let isOnlyLink = call.map { location == $0.url.absoluteString || location == $0.displayText } ?? false
        place = location.isEmpty || isOnlyLink ? nil : location
        let notes = event.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.notes = notes.isEmpty ? nil : notes

        if item.kind != .work, item.move == nil, !event.isAllDay {
            if event.hasAttendees {
                lockedNote = "Holds can't change plans with invitees."
            } else {
                lockedNote = "Holds can't change this plan: its calendar is read-only."
            }
        } else {
            lockedNote = nil
        }
    }

    /// A work meeting from Google with no copy on this device yet. The
    /// calendar line is the device's work calendar, the same calendar.
    public init(item: DayItem, meeting: MeetingInfo, calendarTitle: String, accountTitle: String) {
        self.item = item
        let title = meeting.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.isEmpty ? "(No title)" : title
        let when = meeting.isAllDay ? "All day" : ClockText.range(meeting.start, meeting.end)
        dateLine = "\(DayText.short(meeting.start)) · \(when)"
        start = meeting.start
        externalID = meeting.iCalUID
        if !meeting.guests.isEmpty {
            let count = meeting.guests.count
            let going = meeting.guests.filter { $0.response == "accepted" }.count
            guestSummary = "\(count) \(count == 1 ? "person" : "people") · \(going) going"
        } else {
            guestSummary = nil
        }
        mayBeInvitation = meeting.hasGuests && !meeting.organizerIsSelf
        repeats = nil
        canOpenInCalendar = false
        self.calendarTitle = calendarTitle
        self.accountTitle = accountTitle

        let call = CallLink.find(in: meeting.callTexts + [meeting.location])
        self.call = call
        guests = []
        invitedBy = meeting.organizerIsSelf ? nil : meeting.organizerName
        myStatus = meeting.myResponse.map(Self.myAnswer(google:))

        let location = meeting.location ?? ""
        let isOnlyLink = call.map { location == $0.url.absoluteString || location == $0.displayText } ?? false
        place = location.isEmpty || isOnlyLink ? nil : location
        notes = meeting.notes
        lockedNote = nil
    }

    /// "Home · FastMail", or the calendar alone when the account has no name.
    public var calendarLine: String {
        accountTitle.isEmpty ? calendarTitle : "\(calendarTitle) · \(accountTitle)"
    }

    private static func name(of participant: EKParticipant) -> String {
        if let name = participant.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let address = participant.url.absoluteString
        return address.hasPrefix("mailto:") ? String(address.dropFirst("mailto:".count)) : address
    }

    /// Under a guest's name, as in the mockup: "accepted".
    private static func answer(_ status: EKParticipantStatus) -> String {
        switch status {
        case .accepted: return "accepted"
        case .declined: return "declined"
        case .tentative: return "maybe"
        case .pending: return "no answer yet"
        default: return ""
        }
    }

    /// My own answer in Google's words, as the device's answer reads.
    private static func myAnswer(google: String) -> String {
        switch google {
        case "accepted": return "Accepted"
        case "declined": return "Declined"
        case "tentative": return "Maybe"
        case "needsAction": return "Not answered"
        default: return "Unknown"
        }
    }

    /// My own answer to a work meeting: "Accepted".
    private static func myAnswer(_ status: EKParticipantStatus) -> String {
        switch status {
        case .accepted: return "Accepted"
        case .declined: return "Declined"
        case .tentative: return "Maybe"
        case .pending: return "Not answered"
        default: return "Unknown"
        }
    }
}

/// "Tue, 24 Nov", as in the mockups.
public enum DayText {
    public static func short(_ date: Date) -> String {
        "\(date.formatted(.dateTime.weekday(.abbreviated))), \(date.formatted(.dateTime.day())) \(date.formatted(.dateTime.month(.abbreviated)))"
    }
}
