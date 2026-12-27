import CryptoKit
import Foundation
import Observation
import SyncCore

/// Where the Google sign-in on this device stands.
public enum GoogleStatus: Equatable, Sendable {
    /// No GoogleClient.plist in this build: no sign-in at all.
    case unavailable
    case signedOut
    case signingIn
    case signedIn(account: String)
    /// Google ended the sign-in (a dead refresh token). The name stays for
    /// "Sign In Again"; blocks keep going through the device's calendars.
    case expired(account: String)
}

/// Writing blocks straight into Google. Turned off, the account's plan is
/// only logged next to the device's: the way to check a build against the
/// real work calendar before it writes there.
public enum GoogleBlockWrites {
    public static let enabled = true
    /// The same switch for a device that has the work calendar only in
    /// Google. Off: such a device plans and logs, and writes nothing.
    public static let enabledWithoutDevice = true
}

/// What Remove all blocks did at Google.
public struct BlocksRemoval: Equatable, Sendable {
    public var removed = 0
    /// Blocks still there; nil when Google could not be read.
    public var left: Int?
    /// Why it stopped, in plain words for the log.
    public var stopped: String?

    public init() {}

    public var isComplete: Bool { left == 0 && stopped == nil }
}

/// Work meetings from Google in the grid. Kept as a switch: turned off,
/// Google is read for the blocks only and the screens draw the device's copy.
public enum GoogleMeetingsInGrid {
    public static let enabled = true
}

/// Which way Holds puts blocks into the work calendar.
public enum BlockPath: Equatable, Sendable {
    /// Through the device's calendar, as without a sign-in.
    case device
    /// Straight into Google.
    case google
    /// Through the device for now: Google did not answer several times in a row.
    case notAnswering
    /// Through the device: the signed-in account is not this device's work calendar.
    case otherAccount

    var logText: String {
        switch self {
        case .device: return "through this device"
        case .google: return "straight into Google"
        case .notAnswering: return "through this device, Google isn't answering"
        case .otherAccount: return "through this device, this account is another calendar"
        }
    }

    /// The same without a work calendar on this device: nothing takes over.
    var logTextWithoutDevice: String {
        switch self {
        case .device: return "nowhere for now"
        case .google: return "straight into Google"
        case .notAnswering: return "nowhere for now, Google isn't answering"
        case .otherAccount: return "nowhere, this is not the account chosen for work"
        }
    }
}

/// One line of the Google part of the log. Fixed words only, run through
/// LogSafe once more on the way in.
public struct GoogleLogEntry: Equatable, Sendable {
    public let date: Date
    public let text: String
}

/// Keys in the Secure Enclave for DPoP, or none. The tests put in software keys.
public struct DeviceKeys: Sendable {
    let make: @Sendable () -> (key: DPoPKey, handle: Data)?
    let load: @Sendable (Data) -> DPoPKey?

    public init(make: @escaping @Sendable () -> (key: DPoPKey, handle: Data)?, load: @escaping @Sendable (Data) -> DPoPKey?) {
        self.make = make
        self.load = load
    }

    public static let secureEnclave = DeviceKeys(
        make: {
            guard SecureEnclaveDPoPKey.isAvailable, let key = try? SecureEnclaveDPoPKey() else { return nil }
            return (key, key.handle)
        },
        load: { try? SecureEnclaveDPoPKey(handle: $0) }
    )

    public static let none = DeviceKeys(make: { nil }, load: { _ in nil })
}

/// The Google account on this device, shared by the Mac and the iPhone
/// (build 10A.1, mockups S10Login4 and S10Login3). Signs in, keeps the sign-in
/// alive, notices when Google ends it, and signs out of this device only.
@MainActor
@Observable
public final class GoogleAccount {
    /// How often the sign-in is checked with a refresh. Keeps Google's token
    /// in use (it dies after six months unused) and finds a dead one.
    public static let checkEvery: TimeInterval = 6 * 3600
    static let logLimit = 30

    public private(set) var status: GoogleStatus
    /// A short sentence for the person, under the account row.
    public private(set) var message: String?
    /// "Later" on the "Google signed you out" card.
    public private(set) var cardDismissed: Bool
    public private(set) var log: [GoogleLogEntry] = []
    /// Which way blocks go right now, for the words under Accounts.
    public private(set) var blockPath: BlockPath = .device
    /// The account whose main calendar is the work calendar of this device,
    /// chosen by the person for a device without a copy of its own. Stays
    /// through a sign-out, so Holds knows blocks have nowhere to go. Never
    /// shared with other devices and never logged. Only a salted fingerprint:
    /// the address itself stays in the Keychain.
    private var workAccount: String?

    /// The person chose an account to be this device's work calendar.
    public var hasWorkAccount: Bool { workAccount != nil }

    /// The signed-in address, for the screens.
    public var signedInAddress: String? {
        if case .signedIn(let account) = status { return account }
        return nil
    }

    private let config: GoogleClientConfig?
    private let client: GoogleClient?
    private let vault: GoogleVault
    private let defaults: UserDefaults
    private let deviceKeys: DeviceKeys
    private let now: () -> Date
    /// Build 10A.2b: waits between two answers about the same date. The
    /// tests pass one that returns at once.
    private let pause: @Sendable (TimeInterval) async -> Void
    /// Review 2026-12-01 20:35, 1: dates of a series that had their own
    /// answer when "accept the others" started and are not yet put back.
    /// A try that stopped half way leaves Google's "accepted" on them, so
    /// the next try puts these back instead. Memory only, by series id.
    @ObservationIgnored private var notPutBack: [String: [SeriesException]] = [:]
    /// The current access token, in memory only, never written anywhere.
    @ObservationIgnored private var access: (token: String, until: Date)?
    @ObservationIgnored private var checking = false
    /// The Keychain could not be read (for example before the first unlock):
    /// read again before the next check instead of trusting "signed out".
    @ObservationIgnored private var readFailed = false
    /// Google refused the device key at a sign-in: the next sign-ins until
    /// Holds quits go without it. Memory only (Fable review 2026-12-01, 1):
    /// one bad moment, such as a wrong clock, must not turn the key off for good.
    @ObservationIgnored private var dpopRefused = false
    /// Goes up with every sign-in, sign-out and ended sign-in. A check that
    /// started before one of them writes nothing when it comes back (review, 3).
    @ObservationIgnored private var generation = 0
    /// Build 10A.3a (Fable 2026-12-01, 2): since when the device key has failed
    /// to load. A locked or busy device must not end the sign-in; a key that
    /// stays unusable for a day does.
    @ObservationIgnored private var keyFailingSince: Date?
    static let keyFailureLimit: TimeInterval = 24 * 3600
    static let windowCheckEvery: TimeInterval = 60

    enum Keys {
        static let cardDismissed = "holds.google.cardDismissed"
        static let workAccount = "holds.google.workAccount"
        /// Kept by the first 10A.1 builds; now in memory only (review, 1).
        static let oldDPoPRefused = "holds.google.dpopRefused"
    }

    public init(config: GoogleClientConfig?,
                vault: GoogleVault = KeychainVault(),
                transport: GoogleTransport = URLSessionTransport(),
                defaults: UserDefaults = .standard,
                deviceKeys: DeviceKeys = .secureEnclave,
                now: @escaping @Sendable () -> Date = { Date() },
                pause: @escaping @Sendable (TimeInterval) async -> Void = { seconds in
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                }) {
        self.config = config
        self.pause = pause
        self.vault = vault
        self.defaults = defaults
        self.deviceKeys = deviceKeys
        self.now = now
        client = config.map { GoogleClient(config: $0, transport: transport, now: now) }
        cardDismissed = defaults.bool(forKey: Keys.cardDismissed)
        workAccount = defaults.string(forKey: Keys.workAccount)
        defaults.removeObject(forKey: Keys.oldDPoPRefused)
        status = config == nil ? .unavailable : .signedOut
        if config != nil { reload() }
    }

    public var isAvailable: Bool { status != .unavailable }

    /// The "Google signed you out" card in My day and the menu bar.
    public var showsSignedOutCard: Bool {
        if case .expired = status { return !cardDismissed }
        return false
    }

    // MARK: Sign in

    /// Opens Google's page through `window` (the system's sign-in window),
    /// exchanges the code, checks the token on the Calendar API and keeps the
    /// sign-in in the Keychain. Holds asks for one access: calendar.events.
    public func signIn(window: (URL, String) async throws -> URL) async {
        guard let config, let client else { return }
        if status == .signingIn { return }
        let before = status
        var hint: String?
        if case .expired(let account) = before, account.contains("@") { hint = account }
        status = .signingIn
        message = nil
        note("sign-in started")
        do {
            let request = try AuthRequest(config: config, loginHint: hint)
            let callback = try await window(try request.makeURL(), config.redirectScheme)
            let code = try request.code(from: callback)
            let made = dpopRefused ? nil : deviceKeys.make()
            note(made == nil ? "no device key for this sign-in" : "device key made for this sign-in")

            let grant: TokenGrant
            do {
                grant = try await client.exchange(code: code, verifier: request.pkce.verifier, key: made?.key)
            } catch GoogleError.googleRefused(let refusal) where made != nil && refusal.contains("dpop") {
                dpopRefused = true
                note("Google refused the device key at sign-in, the next sign-in goes without it")
                throw GoogleError.googleRefused(code: refusal)
            }
            guard let firstRefresh = grant.refreshToken else { throw GoogleError.googleRefused(code: "no_refresh_token") }
            note("code exchanged")

            var latest = grant
            var refreshToken = firstRefresh
            var bound: Bool?
            if let made {
                let probe = try await probeBinding(client: client, refreshToken: firstRefresh, key: made.key)
                bound = probe.bound
                if let fresh = probe.grant {
                    latest = fresh
                    if let rotated = fresh.refreshToken { refreshToken = rotated }
                }
            }

            let account: String
            do {
                account = try await client.accountAddress(accessToken: latest.accessToken)
                note("Calendar API answered")
            } catch let error as GoogleError {
                note("Calendar API check failed (\(error.logText))")
                throw error
            }

            // Not bound: the key is of no use, so it is not kept.
            let keep = bound == false ? nil : made?.handle
            try vault.write(StoredGoogle(account: account, refreshToken: refreshToken, deviceKey: keep,
                                         dpopBound: bound, lastCheck: now()))
            readFailed = false
            generation += 1
            access = (latest.accessToken, latest.expiresAt)
            status = .signedIn(account: account)
            setCardDismissed(false)
            note("signed in and saved on this device")
        } catch {
            let failure = error as? GoogleError ?? .network
            status = before
            message = Self.text(for: failure)
            note("sign-in stopped (\(failure.logText))")
        }
    }

    /// Probe of build 10A.1 (Fable 2026-12-01): is the refresh token bound to
    /// the device key? A refresh without the proof must fail if it is; then a
    /// refresh with the proof must work. The result goes to the log.
    private func probeBinding(client: GoogleClient, refreshToken: String, key: DPoPKey) async throws -> (bound: Bool?, grant: TokenGrant?) {
        do {
            let plain = try await client.refresh(refreshToken: refreshToken, key: nil)
            note("DPoP check: a refresh without the key worked, the token is not bound")
            return (false, plain)
        } catch GoogleError.network {
            note("DPoP check skipped, no connection")
            return (nil, nil)
        } catch let error as GoogleError {
            note("DPoP check: a refresh without the key was refused (\(error.logText))")
        }
        do {
            let proved = try await client.refresh(refreshToken: refreshToken, key: key)
            note("DPoP check: a refresh with the key works, the token is bound")
            return (true, proved)
        } catch {
            let failure = error as? GoogleError ?? .network
            dpopRefused = true
            note("DPoP check: a refresh with the key failed too (\(failure.logText)), the next sign-in goes without it")
            throw failure
        }
    }

    // MARK: Sign out

    /// Removes the sign-in from this device only. The token is not revoked at
    /// Google: that would end the sign-in on every device (stage 10, 2026-11-30).
    public func signOut() {
        guard config != nil, status != .signingIn else { return }
        do {
            try vault.delete()
        } catch {
            let failure = error as? GoogleError ?? .keychain(status: 0)
            message = "Holds couldn’t remove the sign-in from this device. Try again."
            note("sign-out failed (\(failure.logText))")
            return
        }
        access = nil
        readFailed = false
        generation += 1
        status = .signedOut
        message = nil
        forgetWorkCalendar()
        setCardDismissed(false)
        note("signed out on this device, other devices stay signed in")
    }

    // MARK: Check

    /// Refreshes the token when the last check is older than `checkEvery`.
    /// "invalid_grant" means Google ended the sign-in: the card appears.
    /// No connection: nothing changes, the next check tries again.
    public func checkIfDue() async {
        guard client != nil, !checking else { return }
        reloadIfNeeded()
        guard case .signedIn = status, let stored = try? vault.read(), stored.refreshToken != nil else { return }
        if let last = stored.lastCheck, now().timeIntervalSince(last) < Self.checkEvery { return }
        checking = true
        defer { checking = false }
        do {
            let token = try await refreshNow()
            note("sign-in checked")
            if let client { await learnAddress(client: client, accessToken: token) }
        } catch GoogleError.signedOut {
            // Already in the log, and the card is up.
        } catch GoogleError.cancelled {
            // Signed out or in again while waiting: nothing to report.
        } catch {
            let failure = error as? GoogleError ?? .network
            note("check skipped (\(failure.logText))")
        }
    }

    // MARK: Invitations (10A.2)

    /// The meeting at Google where this account is a guest, or nil: not
    /// signed in, not found there, organized by this account, or no answer
    /// from Google. Nothing about the meeting goes to the log.
    public func invitation(iCalUID: String, start: Date) async -> Invitation? {
        reloadIfNeeded()
        guard let client, case .signedIn = status, !iCalUID.isEmpty else { return nil }
        do {
            let found = try await withToken { token in
                try await client.invitation(accessToken: token, iCalUID: iCalUID, start: start)
            }
            note(found == nil ? "no invitation at Google for this meeting" : "invitation found")
            return found
        } catch GoogleError.signedOut {
            return nil
        } catch GoogleError.cancelled {
            return nil
        } catch {
            let failure = error as? GoogleError ?? .network
            note("invitation lookup failed (\(failure.logText))")
            return nil
        }
    }

    // MARK: Meeting cards

    /// What the last read says about a meeting the screens show, at once.
    /// nil for an id that is not a meeting from Google.
    public func meetingSummary(id: String) -> MeetingInfo? {
        shownMeeting(id).map(WorkWindow.summary)
    }

    /// The meeting in full, read from Google for its card: place, call link,
    /// organizer and guests. nil when it can't be read; the log says only
    /// that, with the reason.
    public func meetingDetails(id: String) async -> MeetingInfo? {
        guard let client, case .signedIn = status, let event = shownMeeting(id) else { return nil }
        do {
            let found = try await withToken { token in
                try await client.meetingDetails(accessToken: token, eventID: event.id)
            }
            if found == nil { note("meeting details: not at Google any more") }
            return found
        } catch GoogleError.signedOut {
            return nil
        } catch GoogleError.cancelled {
            return nil
        } catch {
            note("meeting details not read (\((error as? GoogleError ?? .network).logText))")
            return nil
        }
    }

    private func shownMeeting(_ id: String) -> WindowEvent? {
        guard id.hasPrefix(WorkMeetings.idPrefix) else { return nil }
        return meetingsShown?.events.first { WorkWindow.meetingID($0) == id }
    }

    /// Sends this account's answer, for one occurrence or the whole series.
    /// Returns the answer Google keeps.
    ///
    /// Build 10A.2b: a date answered on its own keeps that answer when the
    /// series answer stays the same, and takes the new one when it changes
    /// (probes 2026-12-01 18:19 and 18:38). "All" therefore also answers each
    /// such date still to come, at most `seriesDatesLimit`; `iCalUID` finds
    /// them. The organizer gets one mail per such date.
    public func answer(_ invitation: Invitation, with answer: InvitationAnswer, wholeSeries: Bool,
                       iCalUID: String? = nil) async throws -> InvitationAnswer {
        guard let client, case .signedIn = status else { throw GoogleError.signedOut }
        let seriesID = wholeSeries ? invitation.seriesID : nil
        let kept = try await respond(client, eventID: seriesID ?? invitation.eventID, invitation, answer)
        // A newer answer replaces what a stopped "accept the others" kept.
        if let seriesID {
            notPutBack[seriesID] = nil
        } else if let series = invitation.seriesID {
            notPutBack[series]?.removeAll { $0.eventID == invitation.eventID }
        }
        guard let seriesID, let iCalUID, !iCalUID.isEmpty else {
            note("answer sent (\(kept.rawValue)\(wholeSeries ? ", whole series" : ""))")
            return kept
        }
        // Review 20:35, 4: the series has the answer even when its dates
        // could not follow; the card says so instead of "not sent".
        let changed: String
        do {
            changed = try await matchDates(client, invitation, seriesID: seriesID, iCalUID: iCalUID, to: kept, skipping: nil)
        } catch {
            throw PartlyAnswered(kept: kept, missing: .otherDates)
        }
        note("answer sent (\(kept.rawValue), whole series, \(changed))")
        return kept
    }

    /// Build 10A.2b (mockup S10gSeriesAnswer): "Decline this one, accept the
    /// others". Only dates not answered yet are accepted: a date answered on
    /// its own keeps that answer, before this one or after it (Anton
    /// 2026-12-01 19:25). Google overwrites such dates when the series answer
    /// changes (probe 18:38), so they are read first, the series is accepted,
    /// each one Google changed gets its own answer back, and this date is
    /// declined last. Throws `PartlyAnswered` when the series is accepted and
    /// this date is not declined.
    public func declineThisAcceptOthers(_ invitation: Invitation, iCalUID: String?) async throws -> InvitationAnswer {
        guard let client, case .signedIn = status else { throw GoogleError.signedOut }
        guard let seriesID = invitation.seriesID, let iCalUID, !iCalUID.isEmpty else {
            return try await answer(invitation, with: .declined, wholeSeries: false, iCalUID: iCalUID)
        }
        // Nothing is sent before this read: a failure here changes nothing.
        let read: [SeriesException]
        do {
            read = try await withToken { token in
                try await client.ownAnswers(accessToken: token, iCalUID: iCalUID, seriesID: seriesID, after: .distantPast)
            }
        } catch let tooMany as TooManyDates {
            note("answer not sent, too many dates answered on their own")
            throw tooMany
        } catch {
            let failure = error as? GoogleError ?? .network
            note("answer not sent, dates answered on their own not read (\(failure.logText))")
            throw failure
        }
        // A try that stopped half way: its list wins over what Google shows
        // now (review 20:35, 1). Only dates Google will turn to "accepted"
        // need putting back, and only they count (review, 3).
        let saved = notPutBack[seriesID] ?? []
        let savedIDs = Set(saved.map(\.eventID))
        let own = (saved + read.filter { !savedIDs.contains($0.eventID) })
            .filter { $0.eventID != invitation.eventID && $0.answer != .accepted }
        guard own.count <= Self.seriesDatesLimit else {
            note("answer not sent, too many dates answered on their own (\(own.count))")
            throw TooManyDates()
        }
        notPutBack[seriesID] = own
        _ = try await respond(client, eventID: seriesID, invitation, .accepted)
        // Google may mail the organizer "accepted" for a date that had its
        // own answer; ours follows. Mail stamps go by the second, and two in
        // the same second may be applied the wrong way round (Fastmail,
        // 2026-12-01 19:34). A pause puts ours clearly after it.
        await pause(Self.answerGap)

        var restored = 0
        do {
            if !own.isEmpty {
                let now = try await withToken { token in
                    try await client.ownAnswers(accessToken: token, iCalUID: iCalUID, seriesID: seriesID, after: .distantPast)
                }
                let current = Dictionary(now.map { ($0.eventID, $0.answer) }, uniquingKeysWith: { first, _ in first })
                for one in own where current[one.eventID] != one.answer {
                    _ = try await withToken { token in
                        try await client.respond(accessToken: token, eventID: one.eventID, email: invitation.selfEmail, answer: one.answer)
                    }
                    restored += 1
                }
            }
            notPutBack[seriesID] = nil
        } catch {
            let failure = error as? GoogleError ?? .network
            note("other dates accepted, dates answered on their own not put back (\(failure.logText))")
            throw PartlyAnswered(kept: .accepted, missing: .thisDate)
        }

        let kept: InvitationAnswer
        do {
            kept = try await withToken { token in
                try await client.respond(accessToken: token, eventID: invitation.eventID, email: invitation.selfEmail, answer: .declined)
            }
        } catch {
            let failure = error as? GoogleError ?? .network
            note("other dates accepted, this date not declined (\(failure.logText))")
            throw PartlyAnswered(kept: .accepted, missing: .thisDate)
        }
        note("answer sent (declined this date, accepted the others, \(Self.dates(own.count)) kept their own answer, \(restored) put back)")
        return kept
    }

    static let seriesDatesLimit = 20
    /// More than one second, the precision of the stamp in an answer mail.
    static let answerGap: TimeInterval = 3

    private func respond(_ client: GoogleClient, eventID: String, _ invitation: Invitation,
                         _ answer: InvitationAnswer) async throws -> InvitationAnswer {
        do {
            return try await withToken { token in
                try await client.respond(accessToken: token, eventID: eventID, email: invitation.selfEmail, answer: answer)
            }
        } catch {
            let failure = error as? GoogleError ?? .network
            note("answer not sent (\(failure.logText))")
            throw failure
        }
    }

    /// Dates of the series still to come that carry another answer get
    /// `answer` too, except `skipping`. Returns the words for the log.
    private func matchDates(_ client: GoogleClient, _ invitation: Invitation, seriesID: String, iCalUID: String,
                            to answer: InvitationAnswer, skipping: String?) async throws -> String {
        do {
            let own = try await withToken { token in
                try await client.ownAnswers(accessToken: token, iCalUID: iCalUID, seriesID: seriesID, after: now())
            }
            let differing = own.filter { $0.answer != answer && $0.eventID != skipping }
            let sent = Array(differing.prefix(Self.seriesDatesLimit))
            for one in sent {
                _ = try await withToken { token in
                    try await client.respond(accessToken: token, eventID: one.eventID, email: invitation.selfEmail, answer: answer)
                }
            }
            var text = "\(Self.dates(sent.count)) changed separately"
            if differing.count > sent.count { text += ", \(Self.dates(differing.count - sent.count)) left as they were" }
            return text
        } catch let tooMany as TooManyDates {
            note("answer sent for the series, too many dates answered on their own to change")
            throw tooMany
        } catch {
            let failure = error as? GoogleError ?? .network
            note("answer sent for the series, dates answered on their own not changed (\(failure.logText))")
            throw failure
        }
    }

    private static func dates(_ count: Int) -> String {
        "\(count) \(count == 1 ? "date" : "dates")"
    }

    // MARK: Tokens

    /// Runs `work` with a valid access token. A token Google no longer takes
    /// (401) is dropped and the work runs once more with a fresh one.
    private func withToken<T>(_ work: (String) async throws -> T) async throws -> T {
        let token = try await currentAccessToken()
        do {
            return try await work(token)
        } catch GoogleError.badResponse(status: 401) {
            access = nil
            return try await work(try await refreshNow())
        }
    }

    private func currentAccessToken() async throws -> String {
        if let access, access.until > now() { return access.token }
        return try await refreshNow()
    }

    /// A new access token from Google, signed with the kept device key.
    /// "invalid_grant" ends the sign-in and throws `signedOut`; a sign-in or
    /// sign-out while waiting throws `cancelled` and writes nothing.
    private func refreshNow() async throws -> String {
        guard let client, case .signedIn(let account) = status else { throw GoogleError.signedOut }
        guard let stored = try vault.read(), let refreshToken = stored.refreshToken else { throw GoogleError.signedOut }
        // A kept key is always used (review, 2): a sign-in whose binding
        // check was cut off keeps its key with "unknown", and a refresh
        // without the key would then fail every time.
        var key: DPoPKey?
        if let handle = stored.deviceKey {
            guard let loaded = deviceKeys.load(handle) else {
                // 10A.3a (Fable, 2): often the device is locked or busy. Try
                // again later; end the sign-in only after a day of failures.
                let since = keyFailingSince ?? now()
                keyFailingSince = since
                if now().timeIntervalSince(since) >= Self.keyFailureLimit {
                    note("device key unusable for a day, the sign-in can't be used")
                    keyFailingSince = nil
                    expire(stored, account: account)
                    throw GoogleError.signedOut
                }
                note("device key not available right now")
                throw GoogleError.deviceKey
            }
            keyFailingSince = nil
            key = loaded
        }
        let started = generation
        var updated = stored
        do {
            let grant: TokenGrant
            if key != nil, stored.dpopBound == nil {
                // Unknown binding: with the key first, then without it. What
                // works is kept, so the next refresh knows.
                do {
                    grant = try await client.refresh(refreshToken: refreshToken, key: key)
                    updated.dpopBound = true
                    note("DPoP check: a refresh with the key works, the token is bound")
                } catch let error as GoogleError where error != .network && error != .signedOut && error != .deviceKey {
                    // Only Google's refusal says the key is not wanted; a
                    // signing failure on this device keeps it (10A.3a, Fable 3).
                    grant = try await client.refresh(refreshToken: refreshToken, key: nil)
                    updated.dpopBound = false
                    updated.deviceKey = nil
                    note("DPoP check: only a refresh without the key works, the key is dropped")
                }
            } else {
                grant = try await client.refresh(refreshToken: refreshToken, key: key)
            }
            // Signed out, in again or ended while waiting: leave the new state alone.
            guard generation == started, status == .signedIn(account: account) else { throw GoogleError.cancelled }
            access = (grant.accessToken, grant.expiresAt)
            updated.lastCheck = now()
            if let rotated = grant.refreshToken { updated.refreshToken = rotated }
            do { try vault.write(updated) } catch { note("couldn't save the time of the check") }
            return grant.accessToken
        } catch GoogleError.signedOut {
            if generation == started, status == .signedIn(account: account) { expire(stored, account: account) }
            throw GoogleError.signedOut
        }
    }

    /// The check also reads the account's address, so a device signed in
    /// before 10A.2 shows the address instead of the calendar's name without
    /// a new sign-in. An address never gives way to a calendar name: a
    /// calendar with no own events in the first ten keeps what it had.
    /// The address itself never goes to the log.
    private func learnAddress(client: GoogleClient, accessToken: String) async {
        guard case .signedIn(let old) = status else { return }
        let started = generation
        let found: String
        do {
            found = try await client.accountAddress(accessToken: accessToken)
        } catch {
            let failure = error as? GoogleError ?? .network
            note("account address not read (\(failure.logText))")
            return
        }
        guard generation == started, status == .signedIn(account: old) else { return }
        guard found != old, AccountAddress.isAddress(found) || !AccountAddress.isAddress(old) else { return }
        do {
            guard var stored = try vault.read(), stored.refreshToken != nil else { return }
            stored.account = found
            try vault.write(stored)
        } catch {
            note("couldn't save the account address")
            return
        }
        status = .signedIn(account: found)
        note("account address updated")
    }

    /// "Later" on the card.
    public func dismissCard() {
        setCardDismissed(true)
    }

    // MARK: Work calendar

    /// "This account is my work calendar", from a button only. False when
    /// nobody is signed in or the address is not known yet: without it Holds
    /// could not tell this account from another one later.
    @discardableResult
    public func useAsWorkCalendar() -> Bool {
        guard case .signedIn(let account) = status, AccountAddress.isAddress(account) else { return false }
        let mark = Self.fingerprint(account, salt: UUID().uuidString)
        workAccount = mark
        defaults.set(mark, forKey: Keys.workAccount)
        lastWindow = nil
        note("this account is the work calendar of this device")
        return true
    }

    public func stopUsingAsWorkCalendar() {
        guard workAccount != nil else { return }
        workAccount = nil
        defaults.removeObject(forKey: Keys.workAccount)
        lastWindow = nil
        note("this account is no longer the work calendar of this device")
    }

    /// Looks for the account's main calendar among the device's own. One read
    /// of Google, only after a sign-in or a tap. The log gets numbers only.
    public func findWorkCalendar(among calendars: [DeviceCalendar], from: Date, to: Date) async -> WorkCalendarSearch {
        guard let client, let address = signedInAddress, AccountAddress.isAddress(address) else {
            note("work calendar not looked for: no account address")
            return .noAnswer
        }
        let started = generation
        do {
            let read = try await withToken { token in
                try await client.windowEvents(accessToken: token, from: from, to: to)
            }
            guard generation == started else { return .noAnswer }
            let found = WorkWindow.deviceCopy(among: calendars, google: Set(read.events.compactMap(\.iCalUID)),
                                              address: address)
            note("looked for the work calendar among \(calendars.count): \(found == nil ? "only in Google" : "on this device")")
            return found.map { .onDevice(id: $0) } ?? .onlyInGoogle
        } catch {
            note("work calendar not looked for (\((error as? GoogleError ?? .network).logText))")
            return .noAnswer
        }
    }

    /// Signed in with the very account the person chose for work.
    public var isWorkAccountSignedIn: Bool {
        guard case .signedIn(let account) = status, let workAccount,
              let salt = workAccount.split(separator: ":").first else { return false }
        return Self.fingerprint(account, salt: String(salt)) == workAccount
    }

    /// "<salt>:<SHA-256 of salt and the address in lower case, in hex>".
    static func fingerprint(_ address: String, salt: String) -> String {
        let digest = SHA256.hash(data: Data((salt + address.lowercased()).utf8))
        return salt + ":" + digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Reads Google this many times without an answer before Holds blocks
    /// through the device instead: about 15 minutes on the Mac's timer.
    /// Before that a failed read means "no pass".
    static let failuresBeforeDevice = 3
    /// At most this many writes in one pass. A background pass on iPhone gets
    /// about 30 seconds; the rest goes in the next pass.
    public static let writesPerPass = 40
    /// A read this young counts as fresh: the pass that just made it may
    /// write on it without reading Google a second time.
    static let freshFor: TimeInterval = 5

    /// The last read of the work calendar. Passes close together use it
    /// instead of reading Google again; any write of Holds drops it.
    @ObservationIgnored private var lastWindow: (events: [WindowEvent], at: Date, from: Date, defaultMinutes: [Int])?
    @ObservationIgnored private var readFailures = 0
    /// The last read was for a device without its own work calendar.
    @ObservationIgnored private var windowIsOnly = false
    @ObservationIgnored private var pathIsOnly = false
    /// Why the last read failed, so a long silence fills one line of the log
    /// and not all of it.
    @ObservationIgnored private var lastReadFailure: String?
    @ObservationIgnored var writesWithoutDevice = GoogleBlockWrites.enabledWithoutDevice
    /// Own blocks already asked to drop the calendar's reminder in this
    /// launch: asked once each, so nothing can rewrite them in a loop.
    @ObservationIgnored private var silenced: Set<String> = []
    @ObservationIgnored private var lastReadLine: String?

    /// The work meetings of the last read, for the screens. Set only while
    /// Google shows the same calendar as this device.
    @ObservationIgnored public private(set) var meetings: WorkMeetings.Read?
    /// Called when `meetings` changes, to draw the day again.
    @ObservationIgnored public var onMeetings: (() -> Void)?
    /// The meetings of the last read with their reminders, for a device that
    /// has the work calendar only here. nil until Google was read; a read
    /// that failed leaves the last ones.
    @ObservationIgnored public private(set) var alertMeetings: [MeetingAlerts.Meeting]?
    /// Called after every new read, also when nothing changed in it.
    @ObservationIgnored public var onAlertMeetings: (() -> Void)?
    @ObservationIgnored private var alertsReadAt: Date?
    @ObservationIgnored var showsMeetings = GoogleMeetingsInGrid.enabled
    @ObservationIgnored private var meetingsShown: (events: [WindowEvent], from: Date, to: Date)?

    /// Working locations before today, read on their own once a day: the
    /// window starts today, and a past day's row would be empty without them.
    @ObservationIgnored private var pastPlaces: [WorkPlace] = []
    /// The day the past read reached; another day reads again.
    @ObservationIgnored private var pastPlacesUntil: Date?
    @ObservationIgnored private var pastPlacesTried: Date?
    static let pastPlaceDays = 30
    /// After a failed past read: Google is asked again in an hour, not on
    /// every pass.
    static let pastPlacesRetry: TimeInterval = 3600

    /// The work calendar from Google for one pass. Uses the device's calendar
    /// when not signed in, when the account is another calendar than the
    /// device's work calendar, or when Google has not answered several times
    /// in a row. Writes one line to the log only when the numbers change.
    public func readWorkCalendar(from: Date, to: Date, deviceExternalIDs: Set<String>,
                                 willWrite: Bool, fresh: Bool = false, only: Bool = false) async -> RemoteRead {
        reloadIfNeeded()
        guard let client, case .signedIn = status else {
            readFailures = 0
            setPath(.device, only: only)
            showMeetings(nil)
            return only ? .skip(reason: "not signed in to Google") : .useDevice
        }
        // Another account must not get the blocks: it may be a private one.
        if only, !isWorkAccountSignedIn {
            setPath(.otherAccount, only: true)
            showMeetings(nil)
            return .skip(reason: "signed in with another account than the one chosen for work")
        }
        // From the start of today, so the day on screen comes from one place.
        // The planner still gets only what overlaps its own window, as the
        // device's calendar gives it: this morning's blocks would otherwise
        // look like blocks without a plan.
        let readFrom = min(from, Calendar.current.startOfDay(for: now()))
        let events: [WindowEvent]
        let windowFrom: Date
        let readAt: Date
        let defaultMinutes: [Int]
        let keepFor = fresh ? Self.freshFor : Self.windowCheckEvery
        if let cached = lastWindow, now().timeIntervalSince(cached.at) < keepFor, cached.from <= readFrom {
            events = cached.events
            windowFrom = cached.from
            readAt = cached.at
            defaultMinutes = cached.defaultMinutes
        } else {
            let started = generation
            do {
                let read = try await withToken { token in
                    try await client.windowEvents(accessToken: token, from: readFrom, to: to)
                }
                guard generation == started else { return .skip(reason: "signed in or out meanwhile") }
                events = read.events
                windowFrom = readFrom
                readAt = now()
                defaultMinutes = read.defaultMinutes
                lastWindow = (read.events, readAt, readFrom, defaultMinutes)
                readFailures = 0
                lastReadFailure = nil
            } catch GoogleError.signedOut {
                setPath(.device, only: only)
                showMeetings(nil)
                return only ? .skip(reason: "Google ended the sign-in") : .useDevice
            } catch GoogleError.cancelled {
                return .skip(reason: "signed in or out meanwhile")
            } catch {
                let failure = error as? GoogleError ?? .network
                readFailures += 1
                if only {
                    // The last meetings stay: this device has nothing fresher.
                    if readFailures >= Self.failuresBeforeDevice { setPath(.notAnswering, only: true) }
                    if lastReadFailure != failure.logText {
                        lastReadFailure = failure.logText
                        note("read failed (\(failure.logText)), blocks stay as they are")
                    }
                    return .skip(reason: "Google didn't answer")
                }
                if readFailures >= Self.failuresBeforeDevice {
                    setPath(willWrite ? .notAnswering : .device)
                    showMeetings(nil)
                    return .useDevice
                }
                note("read failed (\(failure.logText)), \(readFailures) of \(Self.failuresBeforeDevice)")
                return .skip(reason: "Google didn't answer")
            }
        }
        let inPass = events.filter { $0.interval.overlaps(start: from, end: to) }
        let same = WorkWindow.sameCalendar(device: deviceExternalIDs, google: Set(inPass.compactMap(\.iCalUID)))
        let targets = WorkWindow.targets(inPass)
        let line = "read: \(inPass.count) events, blocks \(PlanShape.blockCount(targets)), \(only ? "no copy on this device" : same.rawValue), "
            + "kinds: \(WorkWindow.typeCounts(events)), places: \(WorkWindow.placeCounts(events))"
        if line != lastReadLine {
            lastReadLine = line
            note(line)
        }
        windowIsOnly = only
        if only {
            setPath(willWrite ? .google : .device, only: true)
            await readPastPlaces(client: client, today: windowFrom)
            // Signed out while the past was read: nothing of it may come back.
            guard isWorkAccountSignedIn else { return .skip(reason: "signed in or out meanwhile") }
            showMeetings(events, from: windowFrom, to: to, at: readAt)
            if alertsReadAt != readAt {
                alertsReadAt = readAt
                alertMeetings = WorkWindow.alertMeetings(events, defaultMinutes: defaultMinutes)
                onAlertMeetings?()
            }
            return .target(targets)
        }
        switch same {
        case .same:
            setPath(willWrite ? .google : .device)
            await readPastPlaces(client: client, today: windowFrom)
            showMeetings(events, from: windowFrom, to: to, at: readAt)
            return .target(targets)
        case .different:
            setPath(willWrite ? .otherAccount : .device)
            showMeetings(nil)
            return .useDevice
        case .unknown:
            setPath(.device)
            showMeetings(nil)
            return .useDevice
        }
    }

    /// Carries out a plan on the events of the last read, one write at a
    /// time. Deletes and renames only Holds' own blocks from that read
    /// (`WorkWindow.isOwnBlock`), each with its version as If-Match: a block
    /// changed since then answers 412 and waits for the next pass. Stops at
    /// "slow down" (403, 429), a lost connection or an ended sign-in.
    public func applyBlocks(_ plan: SyncPlan, blockTitle: String) async -> RemoteApplied {
        var done = RemoteApplied()
        guard let client, case .signedIn = status, let window = lastWindow else {
            done.stopped = "no fresh read of Google"
            return done
        }
        if windowIsOnly, !(writesWithoutDevice && isWorkAccountSignedIn) {
            done.stopped = "writing without a work calendar on this device is off"
            return done
        }
        let byID = Dictionary(window.events.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let started = generation
        var budget = Self.writesPerPass
        var stop: String?
        let limit = "\(Self.writesPerPass) writes in one pass, the rest next pass"

        deletes: for id in plan.deleteIDs {
            guard budget > 0 else { stop = limit; break deletes }
            guard let event = byID[id], WorkWindow.isOwnBlock(event), let etag = event.etag else {
                done.skipped += 1
                continue
            }
            budget -= 1
            switch await attempt(started, { try await client.deleteBlock(accessToken: $0, eventID: event.id, etag: etag) }) {
            case .done:
                done.deleted += 1
                done.deletedIntervals.append(event.interval)
            case .skip: done.skipped += 1
            case .stop(let reason): stop = reason; break deletes
            }
        }
        if stop == nil {
            renames: for id in plan.renameIDs {
                guard budget > 0 else { stop = limit; break renames }
                guard let event = byID[id], WorkWindow.isOwnBlock(event), let etag = event.etag else {
                    done.skipped += 1
                    continue
                }
                budget -= 1
                switch await attempt(started, {
                    try await client.patchBlock(accessToken: $0, eventID: event.id, etag: etag, title: blockTitle)
                }) {
                case .done: done.renamed += 1
                case .skip: done.skipped += 1
                case .stop(let reason): stop = reason; break renames
                }
            }
        }
        if stop == nil {
            creates: for block in plan.create {
                guard budget > 0 else { stop = limit; break creates }
                budget -= 1
                switch await attempt(started, {
                    _ = try await client.insertBlock(accessToken: $0, title: block.title, notes: block.notes,
                                                     start: block.interval.start, end: block.interval.end)
                }) {
                case .done:
                    done.created += 1
                    done.createdIntervals.append(block.interval)
                case .skip: done.skipped += 1
                case .stop(let reason): stop = reason; break creates
                }
            }
        }
        if stop == nil {
            // Own blocks that still take the calendar's reminder, for example
            // ones written through the device before the sign-in.
            let handled = Set(plan.deleteIDs).union(plan.renameIDs)
            // Only blocks still to come, as before the read reached back to
            // the start of the day.
            let loud = window.events.filter {
                $0.end > now() && $0.defaultReminders && WorkWindow.isOwnBlock($0) && !handled.contains($0.id) && !silenced.contains($0.id)
            }
            quiet: for event in loud {
                guard budget > 0, let etag = event.etag else { break quiet }
                budget -= 1
                silenced.insert(event.id)
                switch await attempt(started, { try await client.patchBlock(accessToken: $0, eventID: event.id, etag: etag, title: nil) }) {
                case .done: done.silenced += 1
                case .skip: done.skipped += 1
                case .stop(let reason): stop = reason; break quiet
                }
            }
        }

        done.stopped = stop
        done.hasMore = stop == limit
        if done.wroteSomething || done.skipped > 0 || stop != nil { lastWindow = nil }
        if done.skipped > 0 { note("\(done.skipped) block(s) left for the next pass: changed meanwhile or not Holds' own") }
        if let stop { note("writing stopped: \(stop)") }
        return done
    }

    // MARK: Remove all blocks

    /// How many blocks Holds has in the chosen work account between two
    /// dates; nil when Google can't be read.
    public func countOwnBlocks(from: Date, to: Date) async -> Int? {
        do {
            return try await ownBlocks(from: from, to: to).count
        } catch {
            note("blocks not counted (\((error as? GoogleError ?? .network).logText))")
            return nil
        }
    }

    /// Deletes Holds' own blocks from the chosen work account, by the same
    /// rule as a pass (`WorkWindow.isOwnBlock`). A block changed since the
    /// read is read again once. The answer says how many are left, so nobody
    /// is signed out while blocks stay behind without a word.
    public func removeOwnBlocks(from: Date, to: Date) async -> BlocksRemoval {
        var result = BlocksRemoval()
        guard writesWithoutDevice else {
            result.stopped = "writing without a work calendar on this device is off"
            return result
        }
        guard let client else {
            result.stopped = "no Google sign-in"
            return result
        }
        #if os(iOS)
        // Leaving Holds half way must not leave half of the blocks behind.
        let time = BackgroundTime()
        defer { time.end() }
        #endif
        let started = generation
        rounds: for _ in 0..<2 {
            let blocks: [WindowEvent]
            do {
                blocks = try await ownBlocks(from: from, to: to)
            } catch {
                result.stopped = (error as? GoogleError ?? .network).logText
                break rounds
            }
            var left = blocks.count
            result.left = left
            for event in blocks {
                guard let etag = event.etag else { continue }
                switch await attempt(started, { try await client.deleteBlock(accessToken: $0, eventID: event.id, etag: etag) }) {
                case .done:
                    result.removed += 1
                    left -= 1
                    result.left = left
                case .skip:
                    continue
                case .stop(let reason):
                    result.stopped = reason
                    break rounds
                }
            }
            if left == 0 { break rounds }
        }
        lastWindow = nil
        if result.stopped == nil, let left = result.left, left > 0 { result.stopped = "some blocks changed meanwhile" }
        var text = "remove all blocks: removed \(result.removed)"
        if let left = result.left { text += ", left \(left)" }
        if let stopped = result.stopped { text += ", stopped: \(stopped)" }
        note(text)
        return result
    }

    private func ownBlocks(from: Date, to: Date) async throws -> [WindowEvent] {
        guard let client, isWorkAccountSignedIn else { throw GoogleError.signedOut }
        return try await withToken { token in
            try await client.blockCandidates(accessToken: token, from: from, to: to)
        }.filter(WorkWindow.isOwnBlock)
    }

    private enum WriteOutcome {
        case done, skip, stop(String)
    }

    /// One write with a valid token. 412: the block changed since the read.
    private func attempt(_ started: Int, _ work: (String) async throws -> Void) async -> WriteOutcome {
        guard generation == started else { return .stop("signed in or out meanwhile") }
        do {
            try await withToken { token in try await work(token) }
            return .done
        } catch GoogleError.badResponse(status: 412) {
            return .skip
        } catch GoogleError.badResponse(status: 403), GoogleError.badResponse(status: 429) {
            return .stop("Google asked Holds to slow down")
        } catch GoogleError.signedOut {
            return .stop("Google ended the sign-in")
        } catch {
            return .stop((error as? GoogleError ?? .network).logText)
        }
    }

    /// The month before today, at most once a day, and only while the screens
    /// show Google's meetings. A failure leaves the old places and waits an hour.
    private func readPastPlaces(client: GoogleClient, today: Date) async {
        guard showsMeetings, pastPlacesUntil != today else { return }
        if let tried = pastPlacesTried, now().timeIntervalSince(tried) < Self.pastPlacesRetry { return }
        pastPlacesTried = now()
        guard let from = Calendar.current.date(byAdding: .day, value: -Self.pastPlaceDays, to: today) else { return }
        let started = generation
        do {
            let events = try await withToken { token in
                try await client.workingLocations(accessToken: token, from: from, to: today)
            }
            guard generation == started else { return }
            pastPlaces = WorkWindow.places(events).filter { $0.start < today }
            pastPlacesUntil = today
            note("past places: \(pastPlaces.count)")
        } catch {
            note("past places not read (\((error as? GoogleError ?? .network).logText))")
        }
    }

    /// Hands the screens a new read, or none. The screens are told only
    /// when the meetings or the start change: the end moves with the clock
    /// on every pass, and the read's time only keeps it from going stale.
    private func showMeetings(_ events: [WindowEvent]?, from: Date = .distantPast, to: Date = .distantPast,
                              at: Date = .distantPast) {
        guard showsMeetings, let events else {
            guard meetingsShown != nil else { return }
            meetingsShown = nil
            meetings = nil
            onMeetings?()
            return
        }
        // A stale read was not on screen: the fresh one is news even if the
        // meetings are the same.
        let wasStale = meetings.map { now().timeIntervalSince($0.readAt) > WorkMeetings.maxAge } ?? true
        let places = pastPlaces.filter { $0.start < from } + WorkWindow.places(events)
        let changed = wasStale || (meetingsShown.map { $0.events != events || $0.from != from } ?? true)
            || meetings?.places != places
        meetingsShown = (events, from, to)
        meetings = WorkMeetings.Read(start: from, end: to, readAt: at, events: WorkWindow.meetings(events),
                                     places: places)
        if changed { onMeetings?() }
    }

    private func setPath(_ path: BlockPath, only: Bool = false) {
        guard path != blockPath || only != pathIsOnly else { return }
        if path != blockPath { blockPath = path }
        pathIsOnly = only
        note("blocks go \(only ? path.logTextWithoutDevice : path.logText)")
    }

    /// Back to the device's calendar after a sign-out or an ended sign-in.
    private func forgetWorkCalendar() {
        lastWindow = nil
        pastPlaces = []
        pastPlacesUntil = nil
        pastPlacesTried = nil
        readFailures = 0
        lastReadFailure = nil
        silenced = []
        lastReadLine = nil
        blockPath = .device
        alertMeetings = nil
        alertsReadAt = nil
        showMeetings(nil)
    }

    /// What became of the notifications, in the log: numbers only.
    public func noteNotifications(scheduled: Int, added: Int, removed: Int, failed: Int) {
        note("notifications: \(scheduled) set, \(added) new, \(removed) removed" + (failed > 0 ? ", \(failed) failed" : ""))
    }

    // MARK: Private

    /// The Keychain could not be read earlier (for example before the first
    /// unlock): read it again before trusting "signed out" (10A.3a, Fable 1).
    private func reloadIfNeeded() {
        if readFailed { reload() }
    }

    private func reload() {
        do {
            let stored = try vault.read()
            readFailed = false
            if let stored {
                status = stored.refreshToken == nil ? .expired(account: stored.account) : .signedIn(account: stored.account)
            } else {
                status = .signedOut
            }
        } catch {
            readFailed = true
            status = .signedOut
            let failure = error as? GoogleError ?? .keychain(status: 0)
            note("couldn't read the Keychain (\(failure.logText))")
        }
    }

    private func expire(_ stored: StoredGoogle, account: String) {
        var ended = stored
        ended.refreshToken = nil
        ended.deviceKey = nil
        ended.dpopBound = nil
        do { try vault.write(ended) } catch { note("couldn't save the ended sign-in") }
        access = nil
        generation += 1
        status = .expired(account: account)
        forgetWorkCalendar()
        setCardDismissed(false)
        note("Google ended the sign-in")
    }

    private func setCardDismissed(_ dismissed: Bool) {
        cardDismissed = dismissed
        defaults.set(dismissed, forKey: Keys.cardDismissed)
    }

    private func note(_ text: String) {
        log.append(GoogleLogEntry(date: now(), text: LogSafe.scrub("Google: " + text)))
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }

    /// What the person reads under the account row. Closing the window or
    /// saying no on Google's page needs no sentence.
    static func text(for error: GoogleError) -> String? {
        switch error {
        case .cancelled, .denied:
            return nil
        case .network:
            return "No connection to Google. Try again when you’re online."
        case .scopeNotGranted:
            return "Holds needs access to your calendar events. Sign in again and leave that box ticked."
        case .keychain:
            return "Holds couldn’t keep the sign-in on this device. Try again."
        default:
            return "Google didn’t finish the sign-in. Try again."
        }
    }
}

extension GoogleAccount: WorkCalendarRemote {}
