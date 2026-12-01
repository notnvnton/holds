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

    private var entries: [String: Entry] = [:]
    public var lifetime: TimeInterval

    public init(lifetime: TimeInterval = 30 * 60) {
        self.lifetime = lifetime
    }

    public var isEmpty: Bool { entries.isEmpty }

    /// `id` is the work event's id, as in `TargetEvent.id` and `DayItem.eventID`.
    public mutating func set(_ answer: MyAnswer, for id: String, now: Date = Date()) {
        entries[id] = Entry(answer: answer, at: now)
    }

    /// Drops the answers the calendar now shows, the ones the calendar has
    /// moved past, and the old ones.
    public mutating func prune(target: [TargetEvent], now: Date = Date()) {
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

    /// The answers still waiting, by event id.
    public func answers(now: Date = Date()) -> [String: MyAnswer] {
        var result: [String: MyAnswer] = [:]
        for (id, entry) in entries where now.timeIntervalSince(entry.at) < lifetime {
            result[id] = entry.answer
        }
        return result
    }
}
