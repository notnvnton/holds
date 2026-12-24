import Foundation

/// The calendar new plans go to, as every device knows it: the key of its
/// source, because a calendar's own id and name differ between devices.
///
/// It has its own place in iCloud, apart from `SharedSetup`. Older versions
/// of Holds write that one back whole, without the parts they don't know, and
/// would wipe the choice each time a setting changes there.
public struct NewPlanChoice: Codable, Equatable, Sendable {
    public static let storeKey = "holds.newplans.v1"

    public var key: String
    /// "Mac" or "iPhone": the device it was chosen on.
    public var device: String
    public var savedAt: Date

    public init(key: String, device: String, savedAt: Date) {
        self.key = key
        self.device = device
        self.savedAt = savedAt
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(self)
    }

    public static func decoded(_ data: Data) -> NewPlanChoice? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(NewPlanChoice.self, from: data)
    }

    public enum Sync: Equatable, Sendable {
        case nothing
        /// Send this device's choice to iCloud.
        case publish
        /// Take the choice from iCloud.
        case take(NewPlanChoice)
    }

    /// The later choice wins, whichever device made it.
    public static func sync(remote: NewPlanChoice?, local: NewPlanChoice?) -> Sync {
        guard let remote else { return local == nil ? .nothing : .publish }
        guard let local else { return .take(remote) }
        if SetupSync.newer(remote.savedAt, than: local.savedAt) { return .take(remote) }
        if SetupSync.newer(local.savedAt, than: remote.savedAt) { return .publish }
        return .nothing
    }
}

/// The personal calendars, as the choice needs them.
public struct NewPlanSources: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let key: String
        public let calendarID: String

        public init(key: String, calendarID: String) {
            self.key = key
            self.calendarID = calendarID
        }
    }

    /// Ticked calendars on this device that a plan can be written to, in the
    /// order of the list.
    public let here: [Item]
    /// Every source the person has, on any device.
    public let known: Set<String>
    /// Sources with no calendar on this device.
    public let elsewhere: Set<String>

    public init(here: [Item], known: Set<String>, elsewhere: Set<String> = []) {
        self.here = here
        self.known = known
        self.elsewhere = elsewhere
    }

    /// `writable`: ids of the calendars here that accept changes, in the
    /// order of the list, without the work calendar.
    public init(book: SourceBook, states: [String: SourceState], writable: [String]) {
        let keys = book.keysByCalendar(states)
        let known = Set(book.entries.map(\.key))
        self.init(
            here: writable.compactMap { id in
                guard let key = keys[id], known.contains(key) else { return nil }
                return Item(key: key, calendarID: id)
            },
            known: known,
            elsewhere: known.filter { states[$0]?.calendarID == nil }
        )
    }

    func item(_ key: String?) -> Item? {
        guard let key else { return nil }
        return here.first { $0.key == key }
    }
}

/// Where a new plan goes. Holds never guesses: with no answer that holds
/// here, the person is asked, and nothing is written before that.
public struct NewPlanDefault: Codable, Equatable, Sendable {
    /// The choice for all devices.
    public var shared: NewPlanChoice?
    /// The answer for this device only, given while the shared calendar was
    /// not here. It never travels: two devices with different calendars would
    /// keep overwriting each other.
    public var hereKey: String?

    public init(shared: NewPlanChoice? = nil, hereKey: String? = nil) {
        self.shared = shared
        self.hereKey = hereKey
    }

    public enum Place: Equatable, Sendable {
        case calendar(NewPlanSources.Item)
        case ask
        /// No personal calendar here accepts changes.
        case noCalendar
    }

    public func place(in sources: NewPlanSources) -> Place {
        guard !sources.here.isEmpty else { return .noCalendar }
        if let item = sources.item(sharedKey(in: sources)) ?? sources.item(hereKey) { return .calendar(item) }
        if let only = onlyOne(in: sources) { return .calendar(only) }
        return .ask
    }

    /// The shared calendar when this device doesn't have it, or can't write
    /// to it: Settings says so.
    public func missingKey(in sources: NewPlanSources) -> String? {
        guard let key = sharedKey(in: sources), sources.item(key) == nil else { return nil }
        return key
    }

    /// With a single calendar there is nothing to choose, so no row.
    public func showsInSettings(_ sources: NewPlanSources) -> Bool {
        sources.here.count > 1 || place(in: sources) == .ask
            || (!sources.here.isEmpty && missingKey(in: sources) != nil)
    }

    /// What to do with the choice in iCloud. A choice here for a source that
    /// is gone must not go out: after "Use your Mac setup?" it would replace
    /// the one that came with that setup.
    public func sync(with remote: NewPlanChoice?, in sources: NewPlanSources) -> NewPlanChoice.Sync {
        NewPlanChoice.sync(remote: remote, local: sharedKey(in: sources) == nil ? nil : shared)
    }

    /// The person picked a calendar, in the question or in Settings. True when
    /// the choice is for all devices and has to be sent to iCloud.
    @discardableResult
    public mutating func choose(_ key: String, in sources: NewPlanSources, device: String, now: Date = Date()) -> Bool {
        guard sources.item(key) != nil else { return false }
        if missingKey(in: sources) != nil {
            hereKey = key
            return false
        }
        share(key, device: device, now: now)
        return true
    }

    /// Call before another calendar is ticked: the only one so far was where
    /// plans went, and stays that. Not while Holds is being set up, where the
    /// person is asked instead. True when it has to be sent to iCloud.
    @discardableResult
    public mutating func keepOnlyOne(in sources: NewPlanSources, device: String, now: Date = Date()) -> Bool {
        guard sharedKey(in: sources) == nil, sources.item(hereKey) == nil,
              let only = onlyOne(in: sources) else { return false }
        share(only.key, device: device, now: now)
        return true
    }

    /// Unticking the calendar new plans go to: the calendars to choose from
    /// first. nil: nothing to ask. After the answer the calendar is unticked
    /// and `choose` is called with the sources that are left.
    public func askBeforeRemoving(_ key: String, in sources: NewPlanSources) -> [NewPlanSources.Item]? {
        guard case .calendar(let item) = place(in: sources), item.key == key else { return nil }
        let rest = NewPlanSources(here: sources.here.filter { $0.key != key },
                                  known: sources.known.subtracting([key]), elsewhere: sources.elsewhere)
        if rest.here.isEmpty { return nil }
        // Another device may have more calendars than the one left here, so
        // this one is taken without a question only when it is the last of all.
        return onlyOne(in: rest) == nil ? rest.here : nil
    }

    /// A choice for a source that was removed counts as none.
    private func sharedKey(in sources: NewPlanSources) -> String? {
        guard let key = shared?.key, sources.known.contains(key) else { return nil }
        return key
    }

    /// Not when the shared calendar is only missing here: taking the one that
    /// is left would put plans in the wrong calendar without a word.
    private func onlyOne(in sources: NewPlanSources) -> NewPlanSources.Item? {
        guard sources.here.count == 1, sources.elsewhere.isEmpty, missingKey(in: sources) == nil else { return nil }
        return sources.here[0]
    }

    /// Always later than the choice it replaces: a device whose clock runs
    /// ahead would otherwise win over every later answer.
    private mutating func share(_ key: String, device: String, now: Date) {
        var savedAt = now
        if let last = shared?.savedAt, !SetupSync.newer(now, than: last) { savedAt = last.addingTimeInterval(1) }
        shared = NewPlanChoice(key: key, device: device, savedAt: savedAt)
    }
}
