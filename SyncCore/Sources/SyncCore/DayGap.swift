import Foundation

/// What is missing before the day can show everything and block time. The
/// day itself stays on screen: only a card over it says what to do.
public enum DayGap: Equatable, Sendable {
    /// No personal calendar here: there are no plans to show.
    case noPersonalCalendar
    /// Plans show, but there is nowhere to put blocks.
    case noWorkCalendar

    /// One card at a time. Personal calendars first: without them a work
    /// calendar has nothing to block.
    public static func of(hasPersonal: Bool, hasWork: Bool) -> DayGap? {
        if !hasPersonal { return .noPersonalCalendar }
        return hasWork ? nil : .noWorkCalendar
    }
}
