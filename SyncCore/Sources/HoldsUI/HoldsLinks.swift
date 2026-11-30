import Foundation

/// Release 1.0 (12), mockup SReleaseLinks ("ok" Anton 2026-11-30 17:46): the
/// links at the end of Settings on Mac and iPhone. The pages live on
/// ahodge.de as flat files, because a folder named "holds" could shadow the
/// Holds page itself.
public enum HoldsLinks {
    public static let privacy = URL(string: "https://ahodge.de/holds-privacy")!
    public static let support = URL(string: "mailto:holds@ahodge.de?subject=Holds")!

    /// "Holds 1.0 (12)", the line people quote when they write to support.
    public static func versionLine(bundle: Bundle = .main) -> String {
        let info = bundle.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Holds \(version) (\(build))"
    }
}
