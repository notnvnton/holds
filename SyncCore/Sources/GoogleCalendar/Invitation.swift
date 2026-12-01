import Foundation
import Observation

// Build 10A.2 (mockups S10Login3, screens 6 and 11): answer an invitation
// from Holds. Holds sends only its own answer ("attendeesOmitted"), so the
// guest list is never read or written; Google returns only this account's
// line of the guest list ("maxAttendees=1").

/// An answer to an invitation, in Google's words.
public enum InvitationAnswer: String, Sendable, CaseIterable, Equatable {
    case accepted
    case tentative
    case declined
    case needsAction

    /// The three buttons, as in Calendar.
    public static let choices: [InvitationAnswer] = [.accepted, .tentative, .declined]

    public var button: String {
        switch self {
        case .accepted: return "Accept"
        case .tentative: return "Maybe"
        case .declined: return "Decline"
        case .needsAction: return ""
        }
    }

    /// Under the date: "Invitation · not answered yet".
    public var statusLine: String {
        switch self {
        case .accepted: return "Invitation · going"
        case .tentative: return "Invitation · maybe"
        case .declined: return "Invitation · not going"
        case .needsAction: return "Invitation · not answered yet"
        }
    }
}

/// One occurrence of a meeting where this Google account is a guest, not the
/// organizer.
public struct Invitation: Equatable, Sendable {
    /// The occurrence (or the single event) at Google.
    public let eventID: String
    /// The series, for a repeating meeting.
    public let seriesID: String?
    /// This account's address in the guest list.
    public let selfEmail: String
    public let answer: InvitationAnswer
    public let organizer: String?

    public var repeats: Bool { seriesID != nil }

    /// Google's answer to events.list, narrowed to the occurrence that starts
    /// at `start`. nil when this account is not a guest there, or organizes it.
    static func pick(from data: Data, start: Date) -> Invitation? {
        struct Person: Decodable {
            let email: String?
            let displayName: String?
            let isSelf: Bool?
            let organizer: Bool?
            let responseStatus: String?

            enum CodingKeys: String, CodingKey {
                case email, displayName, organizer, responseStatus
                case isSelf = "self"
            }
        }
        struct When: Decodable {
            let dateTime: String?
            let date: String?
        }
        struct Item: Decodable {
            let id: String?
            let status: String?
            let recurringEventId: String?
            let start: When?
            let organizer: Person?
            let attendees: [Person]?
        }
        struct Answer: Decodable { let items: [Item]? }

        guard let items = (try? JSONDecoder().decode(Answer.self, from: data))?.items else { return nil }
        let live = items.filter { $0.status != "cancelled" && $0.id != nil }
        let timed = live.first { item in
            guard let text = item.start?.dateTime, let date = Self.parseTime(text) else { return false }
            return abs(date.timeIntervalSince(start)) < 60
        }
        // A day-long meeting has only a date: the one item for that day.
        guard let item = timed ?? (live.count == 1 && live[0].start?.date != nil ? live[0] : nil),
              let eventID = item.id
        else { return nil }
        if item.organizer?.isSelf == true { return nil }
        guard let me = item.attendees?.first(where: { $0.isSelf == true }),
              me.organizer != true,
              let email = me.email, !email.isEmpty
        else { return nil }
        let answer = InvitationAnswer(rawValue: me.responseStatus ?? "") ?? .needsAction
        let organizerName = item.organizer?.displayName ?? item.organizer?.email
        return Invitation(eventID: eventID, seriesID: item.recurringEventId, selfEmail: email,
                          answer: answer, organizer: organizerName)
    }

    /// The answer Google keeps for this account after a change.
    static func answer(from data: Data) -> InvitationAnswer? {
        struct Person: Decodable {
            let isSelf: Bool?
            let responseStatus: String?

            enum CodingKeys: String, CodingKey {
                case responseStatus
                case isSelf = "self"
            }
        }
        struct Event: Decodable { let attendees: [Person]? }
        guard let event = try? JSONDecoder().decode(Event.self, from: data),
              let me = event.attendees?.first(where: { $0.isSelf == true }),
              let status = me.responseStatus
        else { return nil }
        return InvitationAnswer(rawValue: status)
    }

    static func parseTime(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// RFC 3339 in UTC, as Google wants for timeMin and timeMax.
    static func rfc3339(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// Google event ids are letters, digits and "_" (an occurrence adds
    /// "_20261207T110000Z"). Anything else is refused before it becomes part
    /// of an address.
    static func isSafeEventID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 1024 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    /// Under the buttons, as in the mockup: "Mark gets your answer."
    public static func answerNote(organizer: String?) -> String {
        let name = organizer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { return "The organizer gets your answer." }
        if name.contains("@") { return "\(name) gets your answer." }
        let first = name.split(separator: " ").first.map(String.init) ?? name
        return "\(first) gets your answer."
    }

    /// The UID on the device is the iCalendar UID; a changed occurrence of a
    /// series carries "/RID=…" after it on the Mac (probe 2026-11-29).
    public static func baseUID(_ external: String) -> String {
        guard let range = external.range(of: "/RID=") else { return external }
        return String(external[..<range.lowerBound])
    }
}

/// The invitation part of one details card, the same on Mac and iPhone.
/// Looks the meeting up at Google once, and sends the answer.
@MainActor
@Observable
public final class InvitationCard {
    public enum Phase: Equatable {
        /// Looking, or nothing to show: the card stays as it was.
        case hidden
        case ready(Invitation)
        case sending(Invitation, InvitationAnswer)
    }

    public private(set) var phase: Phase = .hidden
    public private(set) var error: String?
    /// The answer waiting for "Only this one" or "All of them".
    public private(set) var pendingSeriesAnswer: InvitationAnswer?
    /// Called once Google has kept an answer, so the grid can show it before
    /// the calendar on the device catches up.
    @ObservationIgnored public var onAnswered: (@MainActor (InvitationAnswer) -> Void)?

    private let account: GoogleAccount
    private let uid: String
    private let start: Date

    public init(account: GoogleAccount, externalID: String, start: Date) {
        self.account = account
        self.uid = Invitation.baseUID(externalID)
        self.start = start
    }

    public var invitation: Invitation? {
        switch phase {
        case .hidden: return nil
        case .ready(let invitation), .sending(let invitation, _): return invitation
        }
    }

    public var isSending: Bool {
        if case .sending = phase { return true }
        return false
    }

    public func load() async {
        phase = await account.invitation(iCalUID: uid, start: start).map { .ready($0) } ?? .hidden
    }

    /// A tap on Accept, Maybe or Decline. A repeating meeting asks first.
    public func choose(_ answer: InvitationAnswer) {
        guard let invitation, !isSending, pendingSeriesAnswer == nil else { return }
        error = nil
        if invitation.repeats {
            pendingSeriesAnswer = answer
        } else {
            start(answer, wholeSeries: false)
        }
    }

    /// "Only this one" (false), "All of them" (true) or Cancel (nil).
    public func answerSeries(wholeSeries: Bool?) {
        guard let answer = pendingSeriesAnswer else { return }
        pendingSeriesAnswer = nil
        guard let wholeSeries, !isSending else { return }
        start(answer, wholeSeries: wholeSeries)
    }

    /// "Sending" is set at the tap itself, before anything waits, so a
    /// second tap right after it finds the card busy (Fable review 10A.2, 2).
    private func start(_ answer: InvitationAnswer, wholeSeries: Bool) {
        guard let invitation else { return }
        phase = .sending(invitation, answer)
        Task { await send(invitation, answer, wholeSeries: wholeSeries) }
    }

    private func send(_ invitation: Invitation, _ answer: InvitationAnswer, wholeSeries: Bool) async {
        do {
            let kept = try await account.answer(invitation, with: answer, wholeSeries: wholeSeries)
            phase = .ready(Invitation(eventID: invitation.eventID, seriesID: invitation.seriesID,
                                      selfEmail: invitation.selfEmail, answer: kept, organizer: invitation.organizer))
            onAnswered?(kept)
        } catch {
            phase = .ready(invitation)
            self.error = "Holds couldn’t send your answer. Try again."
        }
    }
}
