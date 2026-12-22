import Foundation

/// The words for "no network", the same on the Mac and iPhone.
public enum OfflineText {
    public static let label = "Offline"
    public static let title = "You’re offline"
    public static let detail = "Holds will sync when you’re back online."
    public static let line = title + ". " + detail
    /// How long the line stays after "Sync now".
    public static let shownFor: Duration = .seconds(4)
}
