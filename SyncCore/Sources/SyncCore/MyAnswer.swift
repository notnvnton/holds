import Foundation

/// Build 10A.2 (mockups S10cInvites, variant B, and S10dAnswers): how the
/// person answered a work meeting someone else invited them to. Read from the
/// calendar on the device, so the grid shows it without any sign-in.
public enum MyAnswer: String, Equatable, Sendable {
    case notAnswered
    case maybe
    case going
    case notGoing

    /// Google's words for an answer ("needsAction", "tentative", ...).
    /// nil for anything else.
    public init?(google: String) {
        switch google {
        case "needsAction": self = .notAnswered
        case "tentative": self = .maybe
        case "accepted": self = .going
        case "declined": self = .notGoing
        default: return nil
        }
    }

    /// Drawn as an invitation still open: a dashed outline in the grid.
    public var isOpen: Bool {
        self == .notAnswered || self == .maybe
    }
}

/// Answers sent from Holds that the calendar on the device has not caught up
/// with yet. The grid shows them at once; each one goes when the calendar
/// shows any change (this answer, or one given elsewhere), or after
/// `lifetime`, whichever comes first (Fable review 10A.2, 3).
public struct AnswerOverrides: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        var answer: MyAnswer
        var at: Date
        /// What the calendar showed at the first read after the answer.
        /// Any other value later means the calendar has moved on.
        var seenFirst: MyAnswer?
        var hasSeen = false
    }

    /// Build 10A.2b: "All of them". Every occurrence of the series that ends
    /// after `from` takes the answer; each one goes on its own when the
    /// calendar shows it or moves past it.
    struct Series: Sendable, Equatable {
        var answer: MyAnswer
        var at: Date
        var from: Date
        /// "Decline this one, accept the others": only dates not answered yet.
        var onlyNotAnswered = false
        var seenFirst: [String: MyAnswer] = [:]
        var done: Set<String> = []
    }

    private var entries: [String: Entry] = [:]
    private var series: [String: Series] = [:]
    public var lifetime: TimeInterval

    public init(lifetime: TimeInterval = 30 * 60) {
        self.lifetime = lifetime
    }

    public var isEmpty: Bool { entries.isEmpty && series.isEmpty }

    /// `id` is the work event's id, as in `TargetEvent.id` and `DayItem.eventID`.
    public mutating func set(_ answer: MyAnswer, for id: String, now: Date = Date()) {
        entries[id] = Entry(answer: answer, at: now)
    }

    /// Build 10A.2b: the answer for the whole series of `id`, for every
    /// occurrence that ends after `from`. An answer given before for one of
    /// them gives way ("All"), unless only dates not answered yet take the
    /// series answer ("accept the others"): then it stays. One given after
    /// it always wins.
    public mutating func setSeries(_ answer: MyAnswer, for id: String, from: Date, onlyNotAnswered: Bool = false,
                                   now: Date = Date()) {
        let base = Self.seriesBase(id)
        series[base] = Series(answer: answer, at: now, from: from, onlyNotAnswered: onlyNotAnswered)
        // A date declined on its own a moment ago may still read "not
        // answered", or Google's passing "accepted", on this device: its own
        // answer must keep showing (Anton 2026-12-01 19:31).
        guard !onlyNotAnswered else { return }
        for key in entries.keys where Self.seriesBase(key) == base { entries[key] = nil }
    }

    /// Occurrence ids are "<event id>|<start>" (CalendarBridge): the series
    /// is the part before the last "|".
    static func seriesBase(_ id: String) -> String {
        guard let bar = id.lastIndex(of: "|") else { return id }
        return String(id[..<bar])
    }

    private func covers(_ one: Series, base: String, _ event: TargetEvent) -> Bool {
        Self.seriesBase(event.id) == base && event.interval.end > one.from && !one.done.contains(event.id)
            && (!one.onlyNotAnswered || event.myAnswer == .notAnswered)
    }

    /// Drops the answers the calendar now shows, the ones the calendar has
    /// moved past, and the old ones.
    public mutating func prune(target: [TargetEvent], now: Date = Date()) {
        var keptSeries: [String: Series] = [:]
        for (base, var one) in series {
            guard now.timeIntervalSince(one.at) < lifetime else { continue }
            for event in target where covers(one, base: base, event) {
                guard let shown = event.myAnswer else { continue }
                if shown == one.answer {
                    one.done.insert(event.id)
                } else if let first = one.seenFirst[event.id] {
                    if shown != first { one.done.insert(event.id) }
                } else {
                    one.seenFirst[event.id] = shown
                }
            }
            keptSeries[base] = one
        }
        series = keptSeries

        let seen = Dictionary(target.map { ($0.id, $0.myAnswer) }, uniquingKeysWith: { first, _ in first })
        var kept: [String: Entry] = [:]
        for (id, entry) in entries {
            guard now.timeIntervalSince(entry.at) < lifetime else { continue }
            guard let shown = seen[id] else {
                kept[id] = entry
                continue
            }
            if shown == entry.answer { continue }
            if entry.hasSeen {
                if shown != entry.seenFirst { continue }
                kept[id] = entry
            } else {
                var first = entry
                first.seenFirst = shown
                first.hasSeen = true
                kept[id] = first
            }
        }
        entries = kept
    }

    /// The answers still waiting for these events, by event id: whole series
    /// first, then single occurrences, which win.
    public func answers(for target: [TargetEvent], now: Date = Date()) -> [String: MyAnswer] {
        var result: [String: MyAnswer] = [:]
        for (base, one) in series where now.timeIntervalSince(one.at) < lifetime {
            for event in target where covers(one, base: base, event) { result[event.id] = one.answer }
        }
        for (id, answer) in answers(now: now) { result[id] = answer }
        return result
    }

    /// The answers still waiting for single occurrences, by event id.
    public func answers(now: Date = Date()) -> [String: MyAnswer] {
        var result: [String: MyAnswer] = [:]
        for (id, entry) in entries where now.timeIntervalSince(entry.at) < lifetime {
            result[id] = entry.answer
        }
        return result
    }
}
