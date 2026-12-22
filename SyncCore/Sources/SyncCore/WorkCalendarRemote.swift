import Foundation

/// What a pass finds when it asks the signed-in account for the work calendar.
public enum RemoteRead: Sendable {
    /// Block through the device's calendar this time: no sign-in, another
    /// account, or the account has not answered several times in a row.
    case useDevice
    /// The account did not answer. No pass this time: half a picture of the
    /// work calendar is never planned against.
    case skip(reason: String)
    /// The work calendar as the account has it, in the planner's shape.
    case target([TargetEvent])
}

/// What one write of a plan to the account did. A write never throws: it
/// stops at the first answer that says "not now" and tells why.
public struct RemoteApplied: Equatable, Sendable {
    public var created = 0
    public var deleted = 0
    public var renamed = 0
    /// Own blocks that still had the calendar's reminder and lost it.
    public var silenced = 0
    /// Blocks left for the next pass: changed meanwhile, or not Holds' own.
    public var skipped = 0
    /// Intervals of the blocks created and deleted, for the day view.
    public var createdIntervals: [Interval] = []
    public var deletedIntervals: [Interval] = []
    /// Why the write stopped before the end, in plain words for the log.
    public var stopped: String?
    /// It stopped only at Holds' own limit for one pass: the account would
    /// take more right away.
    public var hasMore = false

    public init() {}

    public var wroteSomething: Bool { created + deleted + renamed + silenced > 0 }
}

/// The work calendar through a signed-in account instead of the device's
/// calendar. The engine plans the same way for both; only reading and
/// writing go another way.
@MainActor
public protocol WorkCalendarRemote: AnyObject {
    /// `willWrite` false: the pass only plans through the account and logs,
    /// and the account must not say that blocks go through it.
    /// `fresh`: right before a write. A read kept from earlier passes may miss
    /// a block another device just put in, and planning on it would add a second.
    /// `only`: this device has no copy of the work calendar. There is nothing
    /// to compare the account with, so the person's own choice of account
    /// decides, and the answer is never `useDevice`.
    func readWorkCalendar(from: Date, to: Date, deviceExternalIDs: Set<String>, willWrite: Bool,
                          fresh: Bool, only: Bool) async -> RemoteRead
    /// Carries out `plan` on the events of the last read, one write at a time.
    func applyBlocks(_ plan: SyncPlan, blockTitle: String) async -> RemoteApplied
}
