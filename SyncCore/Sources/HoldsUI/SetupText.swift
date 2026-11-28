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
    public static let cloudRow = "Settings synced"
    public static let cloudNote = "Only your Holds settings sync. Your events stay in your calendars."

    /// "11:42" today, the date as well on another day.
    public static func syncedTime(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
