import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

/// Release 1.0 (12): updates for the Mac build that ships as a DMG, as in
/// Shlinkly. Sparkle reads the feed (`SUFeedURL`) and the public key
/// (`SUPublicEDKey`) from Info.plist, looks for a new version once a day
/// (`SUEnableAutomaticChecks`, so no first-run question) and asks before it
/// installs. The app is sandboxed, so Sparkle installs through its launcher
/// service (`SUEnableInstallerLauncherService` and the two mach-lookup names
/// in Holds.entitlements; sparkle-project.github.io, Sandboxing).
@MainActor
final class Updater {
    static let shared = Updater()

    #if canImport(Sparkle)
    private let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    /// Starts the daily checks. Called once at launch.
    func start() { _ = controller }

    /// "Check for Updates…" in Settings: a check right now, with Sparkle's
    /// own window for the result.
    func checkForUpdates() { controller.checkForUpdates(nil) }
    #else
    func start() {}
    func checkForUpdates() {}
    #endif
}
