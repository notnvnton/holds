import Foundation
import SyncCore

/// One work meeting read in full for its card (events.get). Rooms and other
/// resources are left out of the guests, as Google Calendar counts them apart.
enum MeetingDetails {
    static let maxGuests = 100
    static let fields = "status,iCalUID,summary,description,location,start,end,hangoutLink,conferenceData(entryPoints(entryPointType,uri)),organizer(email,displayName,self),attendees(email,displayName,self,resource,responseStatus),attendeesOmitted"

    private struct When: Decodable {
        let dateTime: String?
        let date: String?
    }
    private struct Person: Decodable {
        let email: String?
        let displayName: String?
        let isSelf: Bool?
        let resource: Bool?
        let responseStatus: String?
        enum CodingKeys: String, CodingKey {
            case email, displayName, resource, responseStatus
            case isSelf = "self"
        }
    }
    private struct EntryPoint: Decodable {
        let entryPointType: String?
        let uri: String?
    }
    private struct Conference: Decodable {
        let entryPoints: [EntryPoint]?
    }
    private struct Event: Decodable {
        let status: String?
        let iCalUID: String?
        let summary: String?
        let description: String?
        let location: String?
        let start: When?
        let end: When?
        let hangoutLink: String?
        let conferenceData: Conference?
        let organizer: Person?
        let attendees: [Person]?
        let attendeesOmitted: Bool?
    }

    /// The meeting, or nil when it is cancelled. An answer Holds can't read
    /// is an error, so the log does not call the meeting gone.
    static func parse(_ data: Data) throws -> MeetingInfo? {
        guard let event = try? JSONDecoder().decode(Event.self, from: data) else {
            throw GoogleError.badResponse(status: 200)
        }
        if event.status == "cancelled" { return nil }
        guard let startWhen = event.start, let endWhen = event.end,
              var start = time(startWhen), var end = time(endWhen) else {
            throw GoogleError.badResponse(status: 200)
        }
        let isAllDay = startWhen.dateTime == nil && startWhen.date != nil
        if isAllDay {
            start = WorkWindow.localDay(start)
            end = WorkWindow.localDay(end)
        }
        let people = (event.attendees ?? []).filter { $0.resource != true }
        let guests = people.map {
            MeetingInfo.Guest(name: name($0) ?? "", response: $0.responseStatus ?? "", isSelf: $0.isSelf == true)
        }
        let video = (event.conferenceData?.entryPoints ?? [])
            .filter { $0.entryPointType == "video" }
            .compactMap(\.uri)
        let notes = event.description.map(PlainText.fromHTML)
        let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
        return MeetingInfo(
            title: event.summary ?? "",
            start: start,
            end: end,
            isAllDay: isAllDay,
            location: location?.isEmpty == false ? location : nil,
            notes: notes?.isEmpty == false ? notes : nil,
            callTexts: [event.hangoutLink].compactMap { $0 } + video + [event.description].compactMap { $0 },
            organizerName: event.organizer.flatMap(name),
            organizerIsSelf: event.organizer?.isSelf == true,
            hasGuests: !people.isEmpty || event.attendeesOmitted == true,
            guests: guests,
            iCalUID: event.iCalUID,
            myResponse: people.first { $0.isSelf == true }?.responseStatus
        )
    }

    private static func name(_ person: Person) -> String? {
        if let name = person.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return person.email
    }

    private static func time(_ when: When) -> Date? {
        if let text = when.dateTime { return Invitation.parseTime(text) }
        if let text = when.date { return Invitation.parseDay(text) }
        return nil
    }
}
