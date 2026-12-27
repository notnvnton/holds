import Foundation
import SyncCore

/// Sends one request and gives back the answer. The real one is
/// URLSessionTransport; the tests put in their own.
public protocol GoogleTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// URLSession without cookies, cache or redirects. A redirect is never
/// followed, so a request with a token can't be sent on to another address.
public final class URLSessionTransport: NSObject, GoogleTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let session: URLSession

    public override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        session = URLSession(configuration: configuration)
        super.init()
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard GoogleHosts.isAllowed(request.url) else { throw GoogleError.blockedHost }
        do {
            let (data, response) = try await session.data(for: request, delegate: self)
            guard let http = response as? HTTPURLResponse else { throw GoogleError.badResponse(status: 0) }
            return (data, http)
        } catch let error as GoogleError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw GoogleError.cancelled
        } catch {
            throw GoogleError.network
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

/// Reads the account's address out of an events.list answer (10A.2).
enum AccountAddress {
    static let fallback = "Google account"

    private struct Person: Decodable {
        let email: String?
        let isSelf: Bool?
        enum CodingKeys: String, CodingKey {
            case email
            case isSelf = "self"
        }
    }
    private struct Item: Decodable {
        let creator: Person?
        let organizer: Person?
        let attendees: [Person]?
    }
    private struct Answer: Decodable {
        let summary: String?
        let items: [Item]?
    }

    /// Creator first, then organizer, then guest; the first one marked
    /// "self" with a real address wins. Then the calendar's name.
    static func pick(from data: Data) -> String {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return fallback }
        let items = answer.items ?? []
        let candidates = items.compactMap(\.creator) + items.compactMap(\.organizer) + items.flatMap { $0.attendees ?? [] }
        for person in candidates where person.isSelf == true {
            if let email = person.email, let address = clean(email) { return address }
        }
        let name = answer.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? fallback : name
    }

    /// One "@" with something on both sides, no spaces or controls, and the
    /// RFC 5321 length limit. Anything else is not shown.
    static func clean(_ text: String) -> String? {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.count <= 254 else { return nil }
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains(".") else { return nil }
        guard !address.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return address
    }

    static func isAddress(_ text: String) -> Bool { clean(text) != nil }
}

/// Talks to Google's token address and the Calendar API. Every request goes
/// through `send`, which refuses any address that is not Google's.
public actor GoogleClient {
    private let config: GoogleClientConfig
    private let transport: GoogleTransport
    private let now: @Sendable () -> Date
    /// The last nonce Google gave for DPoP proofs. Memory only.
    private var nonce: String?

    public init(config: GoogleClientConfig, transport: GoogleTransport, now: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config
        self.transport = transport
        self.now = now
    }

    /// The code from the sign-in for the first tokens. With a key, the
    /// request carries a DPoP proof and Google may bind the refresh token.
    public func exchange(code: String, verifier: String, key: DPoPKey?) async throws -> TokenGrant {
        let request = try TokenRequest.exchange(config: config, code: code, verifier: verifier)
        let data = try await token(request, key: key, jti: { DPoPProof.jti(forCode: code) })
        return try TokenGrant.parse(data, now: now(), requireScope: true)
    }

    /// A new access token. "invalid_grant" means Google ended the sign-in.
    public func refresh(refreshToken: String, key: DPoPKey?) async throws -> TokenGrant {
        let request = try TokenRequest.refresh(config: config, refreshToken: refreshToken)
        do {
            let data = try await token(request, key: key, jti: { try DPoPProof.randomJTI() })
            return try TokenGrant.parse(data, now: now(), requireScope: false)
        } catch GoogleError.googleRefused(code: "invalid_grant") {
            throw GoogleError.signedOut
        }
    }

    /// The address of the signed-in account, for the row in Settings.
    /// "calendar.events" can't ask Google for it directly, so it comes from a
    /// few events of the main calendar: the person who made, organizes or is
    /// a guest of an event is marked "self" when that is this calendar
    /// (Google Events reference). Only those fields are asked for: no titles.
    /// No such event: the name of the main calendar, as before 10A.2.
    public func accountAddress(accessToken: String) async throws -> String {
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: [
            ("maxResults", "10"),
            ("maxAttendees", "1"),
            ("fields", "summary,items(creator(email,self),organizer(email,self),attendees(email,self))"),
        ])
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        return AccountAddress.pick(from: data)
    }

    // MARK: Meetings

    /// One meeting of the main calendar in full, for its card. nil when
    /// Google no longer has it.
    public func meetingDetails(accessToken: String, eventID: String) async throws -> MeetingInfo? {
        guard Invitation.isSafeEventID(eventID) else { return nil }
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events/\(eventID)", query: [
            ("maxAttendees", String(MeetingDetails.maxGuests)),
            ("fields", MeetingDetails.fields),
        ])
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        if response.statusCode == 404 || response.statusCode == 410 { return nil }
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        return try MeetingDetails.parse(data)
    }

    // MARK: Invitations (10A.2)

    /// The occurrence of a meeting in the main calendar that starts at
    /// `start`, if this account is a guest there. Only this account's own
    /// line of the guest list comes back (maxAttendees=1).
    public func invitation(accessToken: String, iCalUID: String, start: Date) async throws -> Invitation? {
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: [
            ("iCalUID", iCalUID),
            ("singleEvents", "true"),
            ("timeMin", Invitation.rfc3339(start.addingTimeInterval(-60))),
            ("timeMax", Invitation.rfc3339(start.addingTimeInterval(60))),
            ("maxAttendees", "1"),
            ("fields", "items(id,status,recurringEventId,start,organizer(email,displayName,self),attendees(email,self,organizer,responseStatus))"),
        ])
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        return Invitation.pick(from: data, start: start)
    }

    /// Build 10A.2b: the occurrences of a series that carry their own answer.
    /// Without singleEvents Google lists a series and its exceptions, not the
    /// plain occurrences (Calendar API guide "Recurring events"). An answer
    /// to the whole series leaves these as they were (probe 2026-12-01 18:19).
    public func ownAnswers(accessToken: String, iCalUID: String, seriesID: String, after: Date) async throws -> [SeriesException] {
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: [
            ("iCalUID", iCalUID),
            ("maxResults", "250"),
            ("maxAttendees", "1"),
            ("fields", "nextPageToken,items(id,status,recurringEventId,originalStartTime,attendees(self,responseStatus))"),
        ])
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        // Review 2026-12-01 20:35, 5: more than one page means far more dates
        // than Holds answers at once; nothing is sent on half a list.
        if Invitation.hasMorePages(data) { throw TooManyDates() }
        return Invitation.ownAnswers(from: data, seriesID: seriesID, after: after)
    }

    /// Sends this account's answer only. "attendeesOmitted" tells Google the
    /// list holds just the participant, so nobody else in it changes.
    /// sendUpdates=all, as Calendar does: who gets mail is checked on a
    /// personal meeting before the work account.
    public func respond(accessToken: String, eventID: String, email: String, answer: InvitationAnswer) async throws -> InvitationAnswer {
        guard Invitation.isSafeEventID(eventID), answer != .needsAction else { throw GoogleError.badAddress }
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events/\(eventID)", query: [
            ("sendUpdates", "all"),
            ("maxAttendees", "1"),
            ("fields", "attendees(self,responseStatus)"),
        ])
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "attendeesOmitted": true,
            "attendees": [["email": email, "responseStatus": answer.rawValue]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        return Invitation.answer(from: data) ?? answer
    }

    // MARK: Work calendar (10A.3a)

    /// Every event of the main calendar that overlaps the window, one per
    /// occurrence (singleEvents), with only the fields the block logic needs.
    /// Google: timeMin bounds the end, timeMax the start, both exclusive, as
    /// the device's own query. Up to four pages of 2500; more is refused, and
    /// a page that fails makes the whole read fail: half a calendar is never
    /// planned against.
    public func windowEvents(accessToken: String, from: Date, to: Date) async throws -> WindowRead {
        var events: [WindowEvent] = []
        var bytes = 0
        var defaultMinutes: [Int]?
        var pageToken: String?
        for _ in 0..<WorkWindow.pageLimit {
            var query: [(String, String)] = [
                ("timeMin", Invitation.rfc3339(from)),
                ("timeMax", Invitation.rfc3339(to)),
                ("singleEvents", "true"),
                ("maxResults", "2500"),
                ("maxAttendees", "1"),
                ("fields", WorkWindow.fields),
            ]
            if let pageToken { query.append(("pageToken", pageToken)) }
            let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: query)
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await send(request)
            guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
            let page = try WorkWindow.page(from: data)
            events += page.events
            bytes += data.count
            defaultMinutes = defaultMinutes ?? page.defaultMinutes
            guard let next = page.nextPageToken else {
                return WindowRead(events: events, bytes: bytes, defaultMinutes: defaultMinutes ?? [])
            }
            pageToken = next
        }
        throw GoogleError.tooManyEvents
    }

    /// Working locations only, for the days before the window: the row above
    /// a past day shows where the person worked. One page; a month holds a
    /// few dozen, so more than 250 is left out rather than read on.
    public func workingLocations(accessToken: String, from: Date, to: Date) async throws -> [WindowEvent] {
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: [
            ("timeMin", Invitation.rfc3339(from)),
            ("timeMax", Invitation.rfc3339(to)),
            ("eventTypes", WorkWindow.workingLocation),
            ("singleEvents", "true"),
            ("maxResults", "250"),
            ("fields", WorkWindow.placeFields),
        ])
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await send(request)
        guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
        return try WorkWindow.page(from: data).events.filter { $0.eventType == WorkWindow.workingLocation }
    }

    // MARK: Blocks

    /// Every event that may be a block between two dates, for Remove all
    /// blocks. Series come back as one entry each: a block is always a single
    /// event, so unfolding a year of meetings would only cost traffic. Google's
    /// text search is not used: how it splits the marker is not documented,
    /// and a block it missed would stay behind.
    func blockCandidates(accessToken: String, from: Date, to: Date) async throws -> [WindowEvent] {
        var events: [WindowEvent] = []
        var pageToken: String?
        for _ in 0..<WorkWindow.pageLimit {
            var query: [(String, String)] = [
                ("timeMin", Invitation.rfc3339(from)),
                ("timeMax", Invitation.rfc3339(to)),
                ("singleEvents", "false"),
                ("maxResults", "2500"),
                ("maxAttendees", "1"),
                ("fields", WorkWindow.blockFields),
            ]
            if let pageToken { query.append(("pageToken", pageToken)) }
            let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: query)
            var request = URLRequest(url: url)
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await send(request)
            guard response.statusCode == 200 else { throw GoogleError.badResponse(status: response.statusCode) }
            let page = try WorkWindow.page(from: data)
            events += page.events
            guard let next = page.nextPageToken else { return events }
            pageToken = next
        }
        throw GoogleError.tooManyEvents
    }

    /// A new block in the main calendar: the title, the Holds marker as plain
    /// text, no guests and no reminders (reminders.useDefault false without
    /// overrides: "no reminders are set", Events reference). Returns Google's id.
    public func insertBlock(accessToken: String, title: String, notes: String, start: Date, end: Date) async throws -> String? {
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events", query: [
            ("sendUpdates", "none"),
            ("fields", "id"),
        ])
        let body: [String: Any] = [
            "summary": title,
            "description": notes,
            "start": ["dateTime": Invitation.rfc3339(start)],
            "end": ["dateTime": Invitation.rfc3339(end)],
            "reminders": ["useDefault": false],
        ]
        let data = try await write(url: url, method: "POST", accessToken: accessToken, etag: nil, body: body)
        return (try? JSONDecoder().decode(IDOnly.self, from: data))?.id
    }

    /// A new title for a block, or only its reminder taken away. Sent with
    /// If-Match: a block changed since Holds read it answers 412 and stays.
    public func patchBlock(accessToken: String, eventID: String, etag: String, title: String?) async throws {
        guard Invitation.isSafeEventID(eventID) else { throw GoogleError.badAddress }
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events/\(eventID)", query: [
            ("sendUpdates", "none"),
            ("fields", "id"),
        ])
        var body: [String: Any] = ["reminders": ["useDefault": false]]
        if let title { body["summary"] = title }
        _ = try await write(url: url, method: "PATCH", accessToken: accessToken, etag: etag, body: body)
    }

    /// Deletes a block, with If-Match. Already gone (404, 410) counts as done.
    public func deleteBlock(accessToken: String, eventID: String, etag: String) async throws {
        guard Invitation.isSafeEventID(eventID) else { throw GoogleError.badAddress }
        let url = try GoogleURL.make("https://www.googleapis.com/calendar/v3/calendars/primary/events/\(eventID)", query: [
            ("sendUpdates", "none"),
        ])
        do {
            _ = try await write(url: url, method: "DELETE", accessToken: accessToken, etag: etag, body: nil)
        } catch GoogleError.badResponse(status: 404), GoogleError.badResponse(status: 410) {
            return
        }
    }

    private struct IDOnly: Decodable {
        let id: String?
    }

    private func write(url: URL, method: String, accessToken: String, etag: String?, body: [String: Any]?) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-Match") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else { throw GoogleError.badResponse(status: response.statusCode) }
        return data
    }

    // MARK: Sending

    private func token(_ base: URLRequest, key: DPoPKey?, jti: () throws -> String) async throws -> Data {
        // Google may ask for its nonce first ("use_dpop_nonce"): one retry.
        for attempt in 0..<2 {
            var request = base
            if let key, let url = request.url {
                let proof = try DPoPProof.make(key: key, method: "POST", url: url, jti: try jti(), nonce: nonce, now: now())
                request.setValue(proof, forHTTPHeaderField: "DPoP")
            }
            let (data, response) = try await send(request)
            if let fresh = response.value(forHTTPHeaderField: "DPoP-Nonce"), !fresh.isEmpty { nonce = fresh }
            if response.statusCode == 200 { return data }
            let code = TokenGrant.errorCode(in: data)
            if code == "use_dpop_nonce", key != nil, attempt == 0 { continue }
            if let code { throw GoogleError.googleRefused(code: code) }
            throw GoogleError.badResponse(status: response.statusCode)
        }
        throw GoogleError.googleRefused(code: "use_dpop_nonce")
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard GoogleHosts.isAllowed(request.url) else { throw GoogleError.blockedHost }
        return try await transport.send(request)
    }
}
