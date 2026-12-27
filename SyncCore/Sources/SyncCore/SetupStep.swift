import Foundation

/// What is left to do once the calendars are picked, one step at a time: a
/// card over the day asks for it.
public enum SetupStep: Equatable, Sendable {
    /// Holds picked the work calendar itself and writes nothing until the yes.
    case addBlocks
    /// The work calendar is only in Google, so nothing on this device
    /// notifies about its meetings. Offered once.
    case notifications

    /// `isCounted`: the work calendar was read, so the number of blocks still
    /// to add is right. `isBlocking`: a pass went through after the yes.
    public static func next(blocksWait: Bool, isCounted: Bool, isBlocking: Bool, worksOnlyInGoogle: Bool,
                            notifies: Bool, wasOffered: Bool) -> SetupStep? {
        if blocksWait { return isCounted ? .addBlocks : nil }
        guard isBlocking, worksOnlyInGoogle, !notifies, !wasOffered else { return nil }
        return .notifications
    }
}
