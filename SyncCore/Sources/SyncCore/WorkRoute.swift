import Foundation

/// Where one pass takes the work calendar from, and so where it may write.
///
/// A device can have the work calendar only through the signed-in account.
/// Then there is no way through the device: an empty device calendar would
/// make every plan look unblocked, and a pass would add all blocks again.
/// The rule lives here, away from the engine, so tests cover it.
public enum WorkRoute: Sendable {
    /// Through the device's own copy of the work calendar.
    case device
    /// Through the account, with the work calendar as it has it.
    case account([TargetEvent])
    /// Nothing is planned and nothing is written this time.
    case noPass(reason: String)

    /// `answer` nil: there is no account to ask.
    public static func decide(onlyThroughAccount: Bool, answer: RemoteRead?) -> WorkRoute {
        switch answer {
        case .target(let events)?:
            return .account(events)
        case .skip(let reason)?:
            return .noPass(reason: reason)
        case .useDevice?, nil:
            return onlyThroughAccount ? .noPass(reason: "no way to the work calendar") : .device
        }
    }
}
