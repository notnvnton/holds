import Foundation

/// Build 6G: the part of the Holds setup that is the same on every device.
/// It travels through iCloud key-value as one JSON value, so a device always
/// reads a whole setup, never half of an old one and half of a new one.
///
/// Stays on each device: which calendar here is which source (the links in
/// `SourceBook`), pause, onboarding, the timer, the Dock, the logs, the widget
/// and "Show reminders" (access to Reminders is given on each device).
public struct SharedSetup: Codable, Equatable, Identifiable, Sendable {
    /// The key of the setup in iCloud key-value. A new format gets a new key.
    public static let storeKey = "holds.setup.v1"

    public var sources: [SourceEntry]
    /// Sources removed on any device. Their blocks are cleared everywhere.
    public var removedKeys: [String]
    /// The work calendar, found on each device by its name.
    public var targetTitle: String?
    /// Only shown on "Use your Mac setup?", never used to find the calendar:
    /// the account can be named differently on another device.
    public var targetAccount: String?
    public var blockTitle: String
    public var skipAllDay: Bool
    public var skipFree: Bool
    public var skipDeclined: Bool
    /// `WeekStart.rawValue`: "system", "monday" or "sunday".
    public var weekStart: String
    public var showWeekNumbers: Bool
    /// "Mac" or "iPhone": the device that saved it.
    public var device: String
    public var savedAt: Date

    public init(sources: [SourceEntry], removedKeys: [String], targetTitle: String?, targetAccount: String? = nil,
                blockTitle: String, skipAllDay: Bool = true, skipFree: Bool = true, skipDeclined: Bool = true,
                weekStart: String = "system", showWeekNumbers: Bool = false, device: String,
                savedAt: Date = Date()) {
        self.sources = sources
        self.removedKeys = removedKeys
        self.targetTitle = targetTitle
        self.targetAccount = targetAccount
        self.blockTitle = blockTitle
        self.skipAllDay = skipAllDay
        self.skipFree = skipFree
        self.skipDeclined = skipDeclined
        self.weekStart = weekStart
        self.showWeekNumbers = showWeekNumbers
        self.device = device
        self.savedAt = savedAt
    }

    /// One saved version, for the sheet that offers it.
    public var id: String {
        "\(device)#\(savedAt.timeIntervalSince1970)"
    }

    /// The same choices, whoever saved them and when. The account name is
    /// left out: it is only shown, and it differs between devices.
    public func sameSettings(as other: SharedSetup) -> Bool {
        sources.sorted { $0.key < $1.key } == other.sources.sorted { $0.key < $1.key }
            && Set(removedKeys) == Set(other.removedKeys)
            && SourceBook.normalized(targetTitle ?? "") == SourceBook.normalized(other.targetTitle ?? "")
            && blockTitle == other.blockTitle
            && skipAllDay == other.skipAllDay
            && skipFree == other.skipFree
            && skipDeclined == other.skipDeclined
            && weekStart == other.weekStart
            && showWeekNumbers == other.showWeekNumbers
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(self)
    }

    public static func decoded(_ data: Data) -> SharedSetup? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(SharedSetup.self, from: data)
    }

    /// A removal wins. If this device removed a source that the other device
    /// still lists (both changed at the same time), the source stays removed,
    /// so its blocks are still cleared. A key never comes back once removed.
    public func keepingRemovals(_ local: [String]) -> SharedSetup {
        var result = self
        var removed = removedKeys
        for key in local where !removed.contains(key) { removed.append(key) }
        if removed.count > SourceBook.removedLimit {
            removed.removeFirst(removed.count - SourceBook.removedLimit)
        }
        let gone = Set(removed)
        result.removedKeys = removed
        result.sources = sources.filter { !gone.contains($0.key) }
        return result
    }

    /// The work calendar on this device for the shared name. The current one
    /// stays if it has that name. Otherwise only a single calendar with the
    /// name is taken; several give nil, and the person picks one. With none,
    /// a calendar the person picked here by hand (`currentIsPicked`) stays.
    public static func targetID(for title: String?, calendars: [LocalCalendar], current: String?,
                                currentIsPicked: Bool = false) -> String? {
        guard let title, !SourceBook.normalized(title).isEmpty else { return nil }
        let present = current.flatMap { id in calendars.first { $0.id == id } }
        if let present, SourceBook.sameName(present.title, title) { return present.id }
        let found = calendars.filter { SourceBook.sameName($0.title, title) }
        if found.count == 1 { return found[0].id }
        if found.isEmpty, currentIsPicked, let present { return present.id }
        return nil
    }

    /// The person chose a work calendar here. Returns the shared name after
    /// it, and whether the choice is only this device's own: when no calendar
    /// here has the shared name, the pick says which one it is here, and the
    /// other devices keep theirs.
    public static func picking(_ title: String, shared: String?, calendars: [LocalCalendar]) -> (shared: String?, picked: Bool) {
        guard let shared, !SourceBook.normalized(shared).isEmpty else { return (title, false) }
        if SourceBook.sameName(title, shared) { return (shared, false) }
        if !calendars.contains(where: { SourceBook.sameName($0.title, shared) }) { return (shared, true) }
        return (title, false)
    }

    /// The work calendar's name here changed from `seen` to `now`. The new
    /// name is shared only when the old one was the shared name, so a name
    /// that differs on purpose on another device is never sent back and forth.
    /// nil: the shared name stays.
    public static func renamedTarget(seen: String?, now: String, shared: String?, picked: Bool) -> String? {
        guard let shared, !SourceBook.normalized(shared).isEmpty else { return now }
        guard !picked, let seen, !SourceBook.sameName(seen, now), SourceBook.sameName(seen, shared) else { return nil }
        return now
    }
}

/// What a device does with the setup in iCloud. Pure rules, tested in
/// `SharedSetupTests`; the apps only carry them out.
public enum SetupSync {
    public struct Local: Equatable, Sendable {
        /// This device already uses the shared setup.
        public var joined: Bool
        /// This device has a setup of its own (a work calendar or sources).
        public var isSetUp: Bool
        /// The person tapped "Start fresh", or set this device up by hand
        /// while no setup was in iCloud yet.
        public var startedFresh: Bool
        /// `savedAt` of the last setup this device saved or took.
        public var lastStamp: Date?
        public var device: String

        public init(joined: Bool, isSetUp: Bool, startedFresh: Bool, lastStamp: Date?, device: String) {
            self.joined = joined
            self.isSetUp = isSetUp
            self.startedFresh = startedFresh
            self.lastStamp = lastStamp
            self.device = device
        }
    }

    public enum Action: Equatable, Sendable {
        case nothing
        /// Save this device's setup to iCloud and use it from now on.
        case publish
        /// Take the setup from iCloud.
        case apply(SharedSetup)
        /// "Use your Mac setup?"
        case offer(SharedSetup)
        /// The same settings on both sides: only note that this device is in.
        case join(Date)
    }

    /// Stamps go through JSON as seconds: under a millisecond apart is the same moment.
    static func newer(_ a: Date, than b: Date) -> Bool {
        a.timeIntervalSince(b) > 0.001
    }

    static func sameMoment(_ a: Date, _ b: Date) -> Bool {
        abs(a.timeIntervalSince(b)) <= 0.001
    }

    public static func decide(remote: SharedSetup?, current: SharedSetup, local: Local) -> Action {
        guard let remote else {
            // The first device: its setup becomes the shared one.
            return local.isSetUp ? .publish : .nothing
        }
        if local.joined {
            // iCloud holds nothing newer than what this device last sent or took.
            let seen = local.lastStamp.map { !newer(remote.savedAt, than: $0) } ?? false
            if remote.sameSettings(as: current) {
                let same = local.lastStamp.map { sameMoment($0, remote.savedAt) } ?? false
                return same ? .nothing : .join(remote.savedAt)
            }
            // Seen already: the difference is a change made here, and it goes
            // out. Otherwise the other device changed something, and it is taken.
            return seen ? .publish : .apply(remote)
        }
        if local.isSetUp {
            if remote.sameSettings(as: current) { return .join(remote.savedAt) }
            if local.startedFresh || remote.device == local.device { return .publish }
            // Both devices were set up apart, before build 6G. Neither one
            // overwrites the other on its own: the person is asked.
            return .offer(remote)
        }
        return local.startedFresh ? .nothing : .offer(remote)
    }
}

/// iCloud key-value for the shared setup. Needs the iCloud key-value
/// capability in the app's entitlements.
///
/// Limits: 1 MB in all, 1024 keys, 1 MB per value. Holds uses two keys
/// with about 1 KB together (`SharedSetupTests.testTypicalSetupIsSmall`).
@MainActor
public final class SetupCloud {
    private let store = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?
    private var identityObserver: NSObjectProtocol?
    /// A change from another device, the first download, or a new iCloud account.
    public var onChange: ((SharedSetup?) -> Void)?

    public init() {}

    /// Signed in to iCloud on this device.
    public var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    public func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onChange?(self.read())
            }
        }
        // Build D4: signing in or out of iCloud changes the status in Settings.
        identityObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.onChange?(self.read())
            }
        }
        store.synchronize()
    }

    public func read() -> SharedSetup? {
        store.data(forKey: SharedSetup.storeKey).flatMap(SharedSetup.decoded)
    }

    public func write(_ setup: SharedSetup) {
        guard let data = setup.encoded() else { return }
        store.set(data, forKey: SharedSetup.storeKey)
        store.synchronize()
    }

    /// A change to it from another device also comes through `onChange`.
    public func readNewPlans() -> NewPlanChoice? {
        store.data(forKey: NewPlanChoice.storeKey).flatMap(NewPlanChoice.decoded)
    }

    public func writeNewPlans(_ choice: NewPlanChoice) {
        guard let data = choice.encoded() else { return }
        store.set(data, forKey: NewPlanChoice.storeKey)
        store.synchronize()
    }
}
