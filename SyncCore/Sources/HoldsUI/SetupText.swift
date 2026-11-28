import Foundation
import SyncCore

/// Build 6G, mockups S6iPhone and S6Mac (approved 2026-11-28): the texts of
/// "Use your Mac setup?" and of the iCloud line in Settings, the same on both
/// devices.
public enum SetupText {
    /// "Use your Mac setup?"
    public static func heading(from device: String) -> String {
        "Use your \(device) setup?"
    }

    public static func body(from device: String) -> String {
        "Holds is already set up on your \(device). Copy the same settings here in one tap."
    }

    public static func summaryLabel(from device: String) -> String {
        "Your \(device) setup"
    }

    public static let summaryNote = "If a calendar is missing here or two have the same name, Holds asks you."

    public static func useButton(from device: String) -> String {
        "Use \(device) setup"
    }

    public static let freshButton = "Start fresh"
    /// On a device that already has a setup of its own (set up before build
    /// 6G): asked again the next time Holds starts.
    public static let laterButton = "Not now"

    /// The summary, row by row.
    public static func rows(_ setup: SharedSetup) -> [(title: String, value: String)] {
        [
            ("Blocks go to", target(setup)),
            ("Plans from", sources(setup)),
            ("Block name", setup.blockTitle),
            ("Skips", skips(setup)),
            ("Week starts", WeekStart(rawValue: setup.weekStart)?.title ?? WeekStart.system.title),
        ]
    }

    /// "Work · Google"
    public static func target(_ setup: SharedSetup) -> String {
        let title = setup.targetTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty else { return "Not chosen" }
        if let account = setup.targetAccount?.trimmingCharacters(in: .whitespacesAndNewlines), !account.isEmpty {
            return "\(title) · \(account)"
        }
        return title
    }

    /// "Home, Family, Travel"
    public static func sources(_ setup: SharedSetup) -> String {
        let names = setup.sources.map(\.displayTitle)
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    /// "All-day, free, declined"
    public static func skips(_ setup: SharedSetup) -> String {
        var parts: [String] = []
        if setup.skipAllDay { parts.append("all-day") }
        if setup.skipFree { parts.append("free") }
        if setup.skipDeclined { parts.append("declined") }
        guard let first = parts.first else { return "Nothing" }
        parts[0] = first.prefix(1).uppercased() + first.dropFirst()
        return parts.joined(separator: ", ")
    }

    // MARK: iCloud in Settings

    public static let cloudLabel = "iCloud"
    /// Build D4 (mockup S6hCloudStatus, Anton 2026-11-28 18:39): a status
    /// instead of a bare time, which read like "nothing happened since 16:17".
    public static let cloudRow = "Settings"
    public static let cloudInSync = "In sync"
    public static let cloudOff = "Not syncing"
    public static let cloudNote = "Only your Holds settings sync. Your events stay in your calendars."

    /// What "In sync" means, on Mac as the tooltip, on iPhone as the bubble:
    /// what is checked and when, and on which device, settings last changed.
    /// Whether the other device is on, iCloud doesn't tell apps; the text
    /// claims only what Holds can know.
    public static func cloudDetail(here: String, lastChange: Date?, by device: String?,
                                   now: Date = Date(), calendar: Calendar = .current) -> String {
        var text = "Your Holds settings are saved in iCloud and match this \(here)."
        if let lastChange {
            text += " Last change: \(changed(lastChange, now: now, calendar: calendar))"
            if let device { text += device == here ? ", on this \(here)" : ", on \(device)" }
            text += "."
        }
        return text
    }

    /// "today at 16:17", "yesterday at 9:05", "26 Nov at 9:05".
    static func changed(_ date: Date, now: Date, calendar: Calendar) -> String {
        let time = ClockText.time(date)
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday at \(time)" }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))) at \(time)"
    }

    /// Under "Not syncing": why, and what brings it back.
    public static func cloudOffNote(here: String) -> String {
        let other = here == "Mac" ? "iPhone" : "Mac"
        let whereToSign = here == "Mac" ? "" : " in Settings"
        return "This \(here) isn't signed in to iCloud, so Holds keeps its settings only here. Sign in to iCloud\(whereToSign) and they match your \(other) again."
    }

    /// "11:42" today, the date as well on another day.
    public static func syncedTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
