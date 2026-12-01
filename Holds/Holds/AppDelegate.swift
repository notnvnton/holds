import AppKit
import HoldsUI

/// App-level events: how Holds was started, a click on its Dock icon, and quitting.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var launchedAtLogin = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAtLogin = Self.isLoginLaunch()
    }

    /// Started at login: menu bar only. Started by the person (Dock, Finder,
    /// Spotlight, Xcode): menu bar and the big window.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if !launchedAtLogin { launchedAtLogin = Self.isLoginLaunch() }
        Updater.shared.start()  // release 1.0 (12): daily update checks
        model.startGoogleChecks()  // build 10A.1: is the Google sign-in still alive
        let time = ClockText.time(Date())
        model.launchNote = launchedAtLogin ? "Started at login, \(time)" : "Started by you, \(time)"
        if launchedAtLogin {
            model.applyDockPolicy()
        } else {
            model.openWindow()
        }
    }

    /// A click on the Dock icon while Holds is already running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.openWindow()
        return false
    }

    /// Cmd+Q and Quit ask first, because quitting stops the sync. A shutdown,
    /// restart or log out goes through without asking.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.quitConfirmed || Self.isSystemQuit() { return .terminateNow }
        model.askToQuit()
        return .terminateCancel
    }

    /// The system marks the launch event when it opens an app at login.
    /// Not yet confirmed for apps registered with SMAppService: checked on M1
    /// with the line in Activity.
    private static func isLoginLaunch() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let property = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        else { return false }
        return property.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// A quit sent by the system for shutdown, restart or log out carries a reason.
    private static func isSystemQuit() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEQuitApplication)
        else { return false }
        return event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }
}
