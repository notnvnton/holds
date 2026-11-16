import Foundation
import SyncCore

extension DayItem {
    /// Over by now. Holds blocks only upcoming plans, so a past plan without
    /// a block is not "not blocked yet": nothing will happen to it.
    public func isPast(now: Date = Date()) -> Bool {
        interval.end <= now
    }

    /// A personal plan that still waits for its block.
    public func waitsForBlock(now: Date = Date()) -> Bool {
        kind == .personal(.pending) && !isPast(now: now)
    }
}
