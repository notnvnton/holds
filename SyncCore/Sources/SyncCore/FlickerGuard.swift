import Foundation

/// The account's calendar hears about a cancelled meeting minutes before the
/// device's calendars do. A personal plan that copies that meeting is then
/// still on the device while its slot looks free, and a block would appear
/// and go again a few minutes later. So a block for a slot where the last
/// read still had a meeting waits a while; every other block goes in at once.
/// Memory only: after a restart a slot may flicker once, as before.
public struct FlickerGuard: Sendable {
    /// Longer than the device's usual delay for a cancelled meeting (about
    /// five minutes for Fastmail on iPhone).
    public static let hold: TimeInterval = 600

    private var lastMeetings: Set<Interval> = []
    private var freedAt: [Interval: Date] = [:]
    private var hasRead = false

    public init() {}

    /// The plan with new blocks for just-freed slots taken out, and how many
    /// were held. Call once per read of the account's calendar.
    public mutating func filter(_ plan: SyncPlan, target: [TargetEvent], now: Date) -> (plan: SyncPlan, held: Int) {
        let meetings = Set(target.filter { Marker(notes: $0.notes) == nil && !$0.isAllDay }.map(\.interval))
        if hasRead {
            for slot in lastMeetings where !meetings.contains(slot) && freedAt[slot] == nil {
                freedAt[slot] = now
            }
        }
        freedAt = freedAt.filter { slot, since in
            !meetings.contains(slot) && now.timeIntervalSince(since) < Self.hold
        }
        lastMeetings = meetings
        hasRead = true

        var kept = plan
        kept.create = plan.create.filter { freedAt[$0.interval] == nil }
        return (kept, plan.create.count - kept.create.count)
    }
}
