import Foundation

/// Build 1.0.1 (6S): blocks carry no reminder. Through the device's calendar
/// an event with no alarm at all takes the work calendar's default reminder
/// at Google; an event with one alarm on a date long gone is kept by Google
/// as "no reminders" (probe 2026-11-30 13:15, Holds Probe; not in Google's
/// documentation). So blocks get one alarm on 1 January 1976, but only in a
/// calendar where Holds has seen a block that rings (review 2026-12-02, 1):
/// iCloud or Exchange blocks that never rang are left as they are.
public enum BlockAlarm {
    /// 1976-01-01 00:00 UTC.
    public static let silentDate = Date(timeIntervalSince1970: 189_302_400)

    /// One alarm as the device reports it: an offset from the start, or a date.
    public struct Seen: Equatable, Sendable {
        public let absoluteDate: Date?
        public init(absoluteDate: Date?) { self.absoluteDate = absoluteDate }
    }

    /// True when the block rings: it has an alarm before its start or on a
    /// real date. A block with no alarm at all is silent as far as the device
    /// can tell, so it is not touched (review 2026-12-02, 1).
    public static func needsSilencing(_ alarms: [Seen]) -> Bool {
        let cutoff = Date(timeIntervalSinceReferenceDate: 0)
        return alarms.contains { alarm in
            guard let date = alarm.absoluteDate else { return true }
            return date >= cutoff
        }
    }
}
