import Foundation

/// What the chosen work calendar looked like when it was last here. The
/// system gives a calendar a new id when its account is turned off and on
/// again, and Holds would then ask for a choice the person already made.
public struct WorkCalendarMark: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let account: String

    public init(id: String, title: String, account: String) {
        self.id = id
        self.title = title
        self.account = account
    }

    /// A calendar on this device right now.
    public struct Candidate: Equatable, Sendable {
        public let mark: WorkCalendarMark
        public let isWritable: Bool

        public init(id: String, title: String, account: String, isWritable: Bool) {
            mark = WorkCalendarMark(id: id, title: title, account: account)
            self.isWritable = isWritable
        }
    }

    /// The same calendar under its new id, or nil when that is not certain.
    /// Blocks will be written there, so the name alone is not enough: the
    /// account must match too, it must be the only one, and never one of the
    /// personal calendars. The system also loses calendars for a moment, and
    /// a namesake in another account must not take over then.
    public func returned(chosenID: String?, calendars: [Candidate], personal: Set<String>) -> String? {
        guard let chosenID, chosenID == id, !SourceBook.normalized(title).isEmpty,
              !calendars.contains(where: { $0.mark.id == chosenID }) else { return nil }
        let found = calendars.filter {
            $0.isWritable && !personal.contains($0.mark.id)
                && SourceBook.sameName($0.mark.title, title) && $0.mark.account == account
        }
        return found.count == 1 ? found[0].mark.id : nil
    }
}
