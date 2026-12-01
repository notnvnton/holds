import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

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

    func with(answer: InvitationAnswer) -> Invitation {
        Invitation(eventID: eventID, seriesID: seriesID, selfEmail: selfEmail, answer: answer, organizer: organizer)
    }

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

    /// Build 10A.2b: occurrences of `seriesID` with their own answer that
    /// start after `after`. Cancelled ones and other series are left out.
    static func ownAnswers(from data: Data, seriesID: String, after: Date) -> [SeriesException] {
        struct Person: Decodable {
            let isSelf: Bool?
            let responseStatus: String?

            enum CodingKeys: String, CodingKey {
                case responseStatus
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
            let originalStartTime: When?
            let attendees: [Person]?
        }
        struct Answer: Decodable { let items: [Item]? }

        guard let items = (try? JSONDecoder().decode(Answer.self, from: data))?.items else { return [] }
        var result: [SeriesException] = []
        for item in items where item.recurringEventId == seriesID && item.status != "cancelled" {
            guard let id = item.id, isSafeEventID(id),
                  let status = item.attendees?.first(where: { $0.isSelf == true })?.responseStatus,
                  let answer = InvitationAnswer(rawValue: status)
            else { continue }
            if let text = item.originalStartTime?.dateTime {
                guard let start = parseTime(text), start >= after else { continue }
            } else if let text = item.originalStartTime?.date {
                guard let day = parseDay(text), day.addingTimeInterval(86_400) > after else { continue }
            } else {
                continue
            }
            result.append(SeriesException(eventID: id, answer: answer))
        }
        return result
    }

    /// Google lists more on another page.
    static func hasMorePages(_ data: Data) -> Bool {
        struct Page: Decodable { let nextPageToken: String? }
        return (try? JSONDecoder().decode(Page.self, from: data))?.nextPageToken != nil
    }

    /// "2026-12-02", midnight UTC.
    static func parseDay(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text)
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

/// Build 10A.2b (mockup S10gSeriesAnswer): what an answer to a repeating
/// meeting covers. The verb is on the button, so no question is needed.
public enum SeriesChoice: Sendable, Hashable {
    case thisOne
    /// Decline only: this date declined, every other date accepted.
    case declineThisAcceptOthers
    case all

    /// The answer the other dates get, or nil when they keep theirs.
    public func others(after answer: InvitationAnswer) -> InvitationAnswer? {
        switch self {
        case .thisOne: return nil
        case .all: return answer
        case .declineThisAcceptOthers: return .accepted
        }
    }
}

extension InvitationAnswer {
    /// Decline offers three choices, Accept and Maybe two.
    public var seriesChoices: [SeriesChoice] {
        self == .declined ? [.thisOne, .declineThisAcceptOthers, .all] : [.thisOne, .all]
    }

    public func label(_ choice: SeriesChoice) -> String {
        switch choice {
        case .declineThisAcceptOthers: return "Decline this one, accept the others"
        case .thisOne: return self == .tentative ? "Maybe for this one" : "\(button) this one"
        case .all: return self == .tentative ? "Maybe for all" : "\(button) all"
        }
    }
}

/// Build 10A.2b: part of an answer reached Google, part did not.
public struct PartlyAnswered: Error, Equatable {
    public enum Missing: Sendable, Equatable {
        /// "Decline this one, accept the others": the others are accepted,
        /// this date is not declined.
        case thisDate
        /// "… all": the series has the answer, some dates answered on their
        /// own do not.
        case otherDates
    }

    /// The answer Google keeps for the date on the card.
    public let kept: InvitationAnswer
    public let missing: Missing
}

/// Build 10A.2b review (2026-12-01 20:35, 3 and 5): more dates with their
/// own answer than Holds sends at once. Nothing was sent for them.
public struct TooManyDates: Error, Equatable {}

/// Build 10A.2b: one occurrence of a series that keeps its own answer.
public struct SeriesException: Equatable, Sendable {
    public let eventID: String
    public let answer: InvitationAnswer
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
    /// the calendar on the device catches up: the answer for this date, and
    /// what was chosen for the other dates of the series.
    @ObservationIgnored public var onAnswered: (@MainActor (InvitationAnswer, SeriesChoice) -> Void)?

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
    /// A tap on Accept, Maybe or Decline. A repeating meeting asks first;
    /// another answer tapped while it asks takes its place.
    public func choose(_ answer: InvitationAnswer) {
        guard let invitation, !isSending else { return }
        error = nil
        if invitation.repeats {
            pendingSeriesAnswer = answer
        } else {
            start(answer, choice: .thisOne)
        }
    }

    /// One of `pendingSeriesAnswer.seriesChoices`, or Cancel (nil).
    public func answerSeries(_ choice: SeriesChoice?) {
        guard let answer = pendingSeriesAnswer else { return }
        pendingSeriesAnswer = nil
        guard let choice, !isSending, answer.seriesChoices.contains(choice) else { return }
        start(answer, choice: choice)
    }

    /// "Sending" is set at the tap itself, before anything waits, so a
    /// second tap right after it finds the card busy (Fable review 10A.2, 2).
    private func start(_ answer: InvitationAnswer, choice: SeriesChoice) {
        guard let invitation else { return }
        phase = .sending(invitation, answer)
        Task { await send(invitation, answer, choice: choice) }
    }

    private func send(_ invitation: Invitation, _ answer: InvitationAnswer, choice: SeriesChoice) async {
        #if os(iOS)
        // Review 2026-12-01 20:35, 2: a few answers in a row with a pause;
        // iOS lets them finish if Holds leaves the screen meanwhile.
        let time = BackgroundTime()
        defer { time.end() }
        #endif
        do {
            let kept: InvitationAnswer
            switch choice {
            case .thisOne:
                kept = try await account.answer(invitation, with: answer, wholeSeries: false, iCalUID: uid)
            case .all:
                kept = try await account.answer(invitation, with: answer, wholeSeries: true, iCalUID: uid)
            case .declineThisAcceptOthers:
                kept = try await account.declineThisAcceptOthers(invitation, iCalUID: uid)
            }
            phase = .ready(invitation.with(answer: kept))
            onAnswered?(kept, choice)
        } catch let partly as PartlyAnswered {
            phase = .ready(invitation.with(answer: partly.kept))
            switch partly.missing {
            case .thisDate:
                error = "Holds accepted the others but couldn’t decline this one. Try again."
                onAnswered?(partly.kept, .declineThisAcceptOthers)
            case .otherDates:
                error = "Holds answered the whole series. Some dates you answered one by one kept their old answer. Try again."
                // Only this date for sure; the calendar shows the rest.
                onAnswered?(partly.kept, .thisOne)
            }
        } catch is TooManyDates {
            phase = .ready(invitation)
            error = "Too many dates in this series have their own answer. Answer it in Google Calendar."
        } catch {
            phase = .ready(invitation)
            self.error = "Holds couldn’t send your answer. Try again."
        }
    }
}

#if os(iOS)
/// Asks iOS for time to finish sending when Holds leaves the screen. Ends
/// once the answers are sent, or when iOS says the time is up.
@MainActor
private final class BackgroundTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Holds answer") { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
