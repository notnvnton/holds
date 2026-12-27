import Foundation

/// The words of Settings, the same on the Mac and iPhone. `device` is "Mac"
/// or "iPhone".
public enum SettingsText {
    // MARK: Sections, in the order they stand on both devices

    public static let calendars = "Calendars"
    public static let blocks = "Blocks"
    public static let notifications = "Notifications"
    public static let look = "Look"
    /// iPhone only.
    public static let shortcuts = "Shortcuts"
    public static let dangerZone = "Danger Zone"
    public static let help = "Help"

    // MARK: Calendars

    public static let blocksGoTo = "Blocks go to"
    public static let blocksGoToNote = "Colleagues see only your main work calendar."
    public static let personalCalendars = "Personal calendars"

    // MARK: Blocks

    public static let blockName = "Block name"
    public static let blockNameNote = "Colleagues see this name and the time. Titles, places and guests stay with you."
    /// On the Mac, while the name typed is not the one in use.
    public static let blockNameUnsaved = "Press Return to save the name."
    public static let dontBlock = "Don’t block time for"
    public static let allDay = "All-day events"
    public static let free = "Events marked as free"
    public static let declined = "Invitations I declined"

    // MARK: Notifications

    /// Only where the work calendar is nowhere but in Google: elsewhere
    /// Calendar notifies already.
    public static let notifyMeetings = "Notify me before work meetings"

    public static func notifyNote(refused: Bool, on device: String) -> String {
        if refused { return "Notifications are off for Holds on this \(device). Allow them and Holds can notify you." }
        let when = "At the times set in your Google Calendar."
        // iOS decides when Holds may look in the background.
        return device == "Mac" ? when : when + " A last-minute change can arrive late."
    }

    /// After a tap on a notification whose meeting is gone.
    public static let meetingGone = "This meeting is no longer in your calendar."

    public static let showReminders = "Show reminders"

    public static func remindersNote(blocked: Bool, on device: String) -> String {
        guard blocked else { return "Reminders with a time show up in your day. Only you see them." }
        return device == "Mac"
            ? "Holds can’t see your reminders. Allow it in System Settings and they show up."
            : "Holds can’t see your reminders. Turn on Full Access in Settings, Holds, Reminders."
    }

    // MARK: Look

    public static let weekStartsOn = "Week starts on"
    public static let weekSystemNote = "System follows Language & Region in Settings."
    public static let weekNumbers = "Show week numbers"
    public static let weekNumbersNote = "In Month"

    // MARK: Danger Zone

    public static let removeAll = "Remove all blocks"

    /// Under the row: what the last removal did, or what a removal leaves alone.
    public static func removeNote(message: String?, hasWorkCalendar: Bool) -> String {
        message ?? (hasWorkCalendar ? "Your own events stay." : "Choose a work calendar first.")
    }

    /// In the question before the removal.
    public static func removeWarning(from place: String) -> String {
        "This deletes every Holds block in \(place), including the ones placed from your other devices. "
            + "Your own events stay untouched. If Holds still runs on another device, that device adds its blocks back."
    }

    // MARK: Help

    public static let support = "Support"
    public static let privacy = "Privacy Policy"
    public static let version = "Version"
}
