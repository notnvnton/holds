import Foundation

/// The moment a work calendar appears on a device that had it only through
/// the signed-in account. The system is still fetching it then, so blocks
/// that exist look missing, and a pass through the device would add every
/// one of them again. For a while such a pass adds nothing.
///
/// Kept between launches: the calendar can come back while Holds is closed.
public enum DeviceReturn {
    /// As long as the wait after a write through the account: the system
    /// fetches a Google calendar every 15 minutes.
    public static let settleTime: TimeInterval = 15 * 60

    private static let onlyKey = "holds.workOnlyThroughAccount"
    private static func returnedKey(_ targetID: String) -> String { "holds.deviceReturnedAt.\(targetID)" }

    /// Told each time an engine is built. `targetID` nil: no work calendar on
    /// this device right now.
    public static func note(onlyThroughAccount: Bool, targetID: String?, defaults: UserDefaults, now: Date = Date()) {
        if onlyThroughAccount {
            defaults.set(true, forKey: onlyKey)
        } else if let targetID, defaults.bool(forKey: onlyKey) {
            defaults.removeObject(forKey: onlyKey)
            defaults.set(now, forKey: returnedKey(targetID))
        }
    }

    /// The calendar came back under a new id: the same wait.
    public static func markReturned(targetID: String, defaults: UserDefaults, now: Date = Date()) {
        defaults.set(now, forKey: returnedKey(targetID))
    }

    public static func isSettling(targetID: String, defaults: UserDefaults, now: Date = Date()) -> Bool {
        guard let returned = defaults.object(forKey: returnedKey(targetID)) as? Date else { return false }
        let since = now.timeIntervalSince(returned)
        return since >= 0 && since < settleTime
    }
}
