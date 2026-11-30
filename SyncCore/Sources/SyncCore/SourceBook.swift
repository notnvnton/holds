import Foundation

/// Stage 6, build 6V: one personal calendar as Holds knows it on every device.
/// The calendar's own id is different on the Mac and the iPhone, and it can
/// change after a full sync, so a source has its own key. The key goes into
/// the marker of every block. The title is how another device finds the same
/// calendar.
public struct SourceEntry: Codable, Hashable, Sendable {
    /// No spaces, no colons: it is written into the marker.
    public var key: String
    public var title: String
    /// "Mac" or "iPhone": where the person ticked it. Shown as "From your Mac".
    public var addedOn: String?

    public init(key: String, title: String, addedOn: String? = nil) {
        self.key = key
        self.title = title
        self.addedOn = addedOn
    }

    /// The name to show. A source moved over from an older build may have
    /// lost its calendar before Holds learnt its title.
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unnamed calendar" : trimmed
    }
}

/// A calendar on this device, as the source list needs it.
public struct LocalCalendar: Equatable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// Where a source stands on this device.
public enum SourceState: Equatable, Sendable {
    /// Read from this calendar here.
    case linked(String)
    /// Several calendars here have the source's name: the person picks one.
    case choose([String])
    /// No calendar for it here, or the person said none of them is it.
    /// This device then leaves the source's blocks alone.
    case notHere

    public var calendarID: String? {
        if case .linked(let id) = self { return id }
        return nil
    }
}

/// The person's personal calendars and how each one is found on this device.
///
/// `entries` and `removedKeys` are the same on every device (they travel
/// through iCloud from build 6G). `links` belong to this device only.
public struct SourceBook: Codable, Equatable, Sendable {
    /// A link to this value means "none of the calendars here is it".
    public static let notHere = ""
    /// Removed keys kept so their blocks can still be cleared everywhere.
    public static let removedLimit = 50

    public var entries: [SourceEntry]
    /// Sources the person removed. Their blocks are deleted by any device.
    public var removedKeys: [String]
    /// Source key to the id of the calendar on this device.
    public var links: [String: String]

    public init(entries: [SourceEntry] = [], removedKeys: [String] = [], links: [String: String] = [:]) {
        self.entries = entries
        self.removedKeys = removedKeys
        self.links = links
    }

    /// Twelve lowercase letters and digits.
    public static func newKey() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
    }

    static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func sameName(_ a: String, _ b: String) -> Bool {
        let left = normalized(a)
        return !left.isEmpty && left == normalized(b)
    }

    /// Builds before 6V kept a list of calendar ids. Each id becomes the key
    /// of its source, so the blocks already in the work calendar keep their
    /// marker and nothing is deleted or added again.
    public static func migrated(from ids: [String], calendars: [LocalCalendar], targetID: String?,
                                device: String) -> SourceBook {
        var book = SourceBook()
        for id in Set(ids).sorted() where id != targetID && !id.isEmpty {
            let title = calendars.first { $0.id == id }?.title ?? ""
            book.entries.append(SourceEntry(key: id, title: title, addedOn: device))
            book.links[id] = id
        }
        return book
    }

    /// Finds every source on this device.
    ///
    /// A link the person or Holds made earlier wins. If its calendar is gone,
    /// the source waits as `notHere`: a calendar that is missing for a moment
    /// must not be swapped for another one with the same name. Only a source
    /// with no link at all is matched by name.
    public func states(calendars: [LocalCalendar], targetID: String?) -> [String: SourceState] {
        var result: [String: SourceState] = [:]
        var used = Set<String>()
        let present = Set(calendars.map(\.id))
        let ordered = entries.sorted { $0.key < $1.key }

        for entry in ordered {
            guard let link = links[entry.key] else { continue }
            if link != Self.notHere, present.contains(link), link != targetID, !used.contains(link) {
                result[entry.key] = .linked(link)
                used.insert(link)
            } else {
                result[entry.key] = .notHere
            }
        }

        for entry in ordered where result[entry.key] == nil {
            let found = calendars
                .filter { $0.id != targetID && !used.contains($0.id) && Self.sameName($0.title, entry.title) }
                .map(\.id)
                .sorted()
            switch found.count {
            case 0:
                result[entry.key] = .notHere
            case 1:
                result[entry.key] = .linked(found[0])
                used.insert(found[0])
            default:
                result[entry.key] = .choose(found)
            }
        }
        return result
    }

    /// Keeps what `states` found by name, and the current title of every
    /// linked calendar. True if anything changed and should be saved.
    ///
    /// Build 6G: with `device`, a title changes only on the device that added
    /// the source. On another device the linked calendar may have another
    /// name on purpose ("Pick a calendar for Travel"); taking it would send
    /// the two names back and forth through iCloud.
    @discardableResult
    public mutating func adopt(_ states: [String: SourceState], calendars: [LocalCalendar], device: String? = nil) -> Bool {
        var changed = false
        for index in entries.indices {
            let key = entries[index].key
            guard let id = states[key]?.calendarID else { continue }
            if links[key] != id {
                links[key] = id
                changed = true
            }
            let owner = device == nil || entries[index].addedOn == nil || entries[index].addedOn == device
            if owner, let calendar = calendars.first(where: { $0.id == id }),
               Self.normalized(calendar.title) != Self.normalized(entries[index].title) {
                entries[index].title = calendar.title
                changed = true
            }
        }
        return changed
    }

    /// Calendar id on this device to the key of its source.
    public func keysByCalendar(_ states: [String: SourceState]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, state) in states {
            if let id = state.calendarID { result[id] = key }
        }
        return result
    }

    public func linkedCalendarIDs(_ states: [String: SourceState]) -> [String] {
        states.values.compactMap(\.calendarID).sorted()
    }

    /// Sources with no calendar on this device, by name.
    public func unlinked(_ states: [String: SourceState]) -> [SourceEntry] {
        entries
            .filter { states[$0.key]?.calendarID == nil }
            .sorted { ($0.displayTitle.lowercased(), $0.key) < ($1.displayTitle.lowercased(), $1.key) }
    }

    /// The sources whose blocks this device may delete: every calendar it can
    /// read (so unticking clears blocks from older builds too), every linked
    /// source, and every removed source. A source with no calendar here is
    /// left out, even if its key looks like a calendar id here.
    public func visibleSourceIDs(_ states: [String: SourceState], calendars: [LocalCalendar],
                                 targetID: String?) -> Set<String> {
        var result = Set(calendars.map(\.id))
        if let targetID { result.remove(targetID) }
        for entry in entries {
            if states[entry.key]?.calendarID != nil {
                result.insert(entry.key)
            } else {
                result.remove(entry.key)
            }
        }
        result.formUnion(removedKeys)
        return result
    }

    // MARK: Changes

    /// Ticking a calendar. A source from another device with the same name
    /// and no calendar here yet is taken over, so both devices share one key.
    public mutating func add(_ calendar: LocalCalendar, states: [String: SourceState], device: String) {
        if states.values.contains(.linked(calendar.id)) { return }
        let waiting = entries
            .sorted { $0.key < $1.key }
            .first { Self.sameName($0.title, calendar.title) && states[$0.key]?.calendarID == nil }
        if let waiting {
            link(waiting.key, to: calendar.id)
            return
        }
        let key = Self.newKey()
        entries.append(SourceEntry(key: key, title: calendar.title, addedOn: device))
        links[key] = calendar.id
    }

    /// The person picked a calendar for a source. Another source linked to
    /// the same calendar lets go of it.
    public mutating func link(_ key: String, to calendarID: String) {
        for (other, id) in links where id == calendarID && other != key {
            links[other] = nil
        }
        links[key] = calendarID
    }

    /// "None of these": this device has no calendar for the source.
    public mutating func markNotHere(_ key: String) {
        links[key] = Self.notHere
    }

    /// Build 6G: the sources from iCloud. Links stay for the sources that
    /// are still there, so a calendar picked here once stays picked.
    public mutating func take(_ setup: SharedSetup) {
        entries = setup.sources
        removedKeys = setup.removedKeys
        let keep = Set(entries.map(\.key))
        links = links.filter { keep.contains($0.key) }
    }

    /// Unticking or "Remove": the source goes on every device, and its
    /// blocks are cleared by whichever device runs next.
    public mutating func remove(_ key: String) {
        entries.removeAll { $0.key == key }
        links[key] = nil
        removedKeys.removeAll { $0 == key }
        removedKeys.append(key)
        if removedKeys.count > Self.removedLimit {
            removedKeys.removeFirst(removedKeys.count - Self.removedLimit)
        }
    }
}

/// The question "Which “Home” do you mean?" and its texts, the same on both
/// devices (mockups S6iPhone and S6Mac, approved 2026-11-28).
public struct SourceQuestion: Identifiable, Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// Several calendars here share the source's name.
        case sameName
        /// The person asked to pick a calendar for a source not found here.
        case pick
    }

    public let key: String
    public let title: String
    public let mode: Mode
    public let candidates: [String]
    /// The device the source came from, when it is not this one.
    public let otherDevice: String?

    public init(key: String, title: String, mode: Mode, candidates: [String], otherDevice: String?) {
        self.key = key
        self.title = title
        self.mode = mode
        self.candidates = candidates
        self.otherDevice = otherDevice
    }

    public var id: String { "\(key)#\(mode == .sameName ? "same" : "pick")" }

    /// For a source that is not linked: which question its button opens.
    public static func make(for entry: SourceEntry, state: SourceState?, calendars: [LocalCalendar],
                            linkedIDs: Set<String>, targetID: String?, device: String) -> SourceQuestion {
        let other = entry.addedOn.flatMap { $0 == device ? nil : $0 }
        if case .choose(let ids)? = state {
            return SourceQuestion(key: entry.key, title: entry.displayTitle, mode: .sameName,
                                  candidates: ids, otherDevice: other)
        }
        let ids = calendars.map(\.id).filter { $0 != targetID && !linkedIDs.contains($0) }
        return SourceQuestion(key: entry.key, title: entry.displayTitle, mode: .pick,
                              candidates: ids, otherDevice: other)
    }

    static func countWord(_ count: Int) -> String {
        switch count {
        case 2: return "two"
        case 3: return "three"
        case 4: return "four"
        case 5: return "five"
        default: return "\(count)"
        }
    }

    public func heading() -> String {
        switch mode {
        case .sameName: return "Which “\(title)” do you mean?"
        case .pick: return "Pick a calendar for “\(title)”"
        }
    }

    public func body(on device: String) -> String {
        switch mode {
        case .sameName:
            let who = otherDevice.map { "Your \($0)" } ?? "Holds"
            return "\(who) uses a calendar called “\(title)”. This \(device) has \(Self.countWord(candidates.count)) with that name. Pick the right one."
        case .pick:
            if let otherDevice {
                return "You added “\(title)” on your \(otherDevice). Pick the calendar on this \(device) that holds the same plans."
            }
            return "Pick the calendar on this \(device) that holds your “\(title)” plans."
        }
    }

    public func listLabel(on device: String) -> String {
        switch mode {
        case .sameName: return "Calendars called “\(title)”"
        case .pick: return "Calendars on this \(device)"
        }
    }

    /// Only for the same-name question.
    public var whyTitle: String { "Why we ask" }

    public var whyText: String {
        let count = Self.countWord(candidates.count)
        let capitalized = count.prefix(1).uppercased() + count.dropFirst()
        return "Holds finds your calendars by name. \(capitalized) have the same name here, so you pick once and Holds remembers."
    }
}

/// Texts for a source with no calendar on this device, in Settings.
public enum SourceText {
    public static func status(_ state: SourceState?, on device: String) -> String {
        if case .choose(let ids)? = state {
            let count = SourceQuestion.countWord(ids.count)
            return "\(count.prefix(1).uppercased() + count.dropFirst()) calendars here have this name"
        }
        return "Not on this \(device)"
    }

    /// "From your Mac", or nil when the source was added on this device.
    public static func fromTag(_ entry: SourceEntry, on device: String) -> String? {
        guard let other = entry.addedOn, other != device else { return nil }
        return "From your \(other)"
    }

    public static func note(_ entry: SourceEntry, state: SourceState?, on device: String) -> String {
        let name = entry.displayTitle
        if case .choose? = state {
            return "Pick which one is \(name). Until then, Holds skips it here."
        }
        if let other = entry.addedOn, other != device {
            return "You added \(name) on your \(other). This \(device) doesn't have it, so Holds skips it here."
        }
        return "This \(device) doesn't have \(name) right now, so Holds skips it here."
    }

    public static func pickButton(_ entry: SourceEntry) -> String {
        "Pick a calendar for \(entry.displayTitle)"
    }

    public static func removeButton(_ entry: SourceEntry) -> String {
        "Remove \(entry.displayTitle)"
    }

    public static func removeNote(_ entry: SourceEntry, target: String) -> String {
        "Removing it stops \(entry.displayTitle) on all your devices and deletes its blocks from \(target)."
    }

    public static func removeQuestion(_ entry: SourceEntry) -> String {
        "Remove \(entry.displayTitle)?"
    }

    public static func removeMessage(_ entry: SourceEntry, target: String) -> String {
        "Holds stops using \(entry.displayTitle) on all your devices and deletes its blocks from \(target). Your own events stay."
    }
}
