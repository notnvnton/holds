import Foundation

/// The words around the work account, the same on the Mac and iPhone.
/// `device` is "Mac" or "iPhone".
public enum WorkAccountText {
    public static let google = "Google"
    public static let accountLabel = "Your work account"
    public static let finding = "Looking for your work calendar…"
    public static let noAnswer = "Google didn’t answer. Try again, or pick a calendar from the list."

    public static func onlyInGoogle(_ device: String) -> String {
        "This calendar isn’t on your \(device). Holds shows your meetings and adds blocks through Google."
    }

    public static func picked(_ address: String) -> String {
        "Signed in as \(address). Holds picked your main calendar."
    }

    public static func isPersonal(_ title: String) -> String {
        "This account’s calendar, \(title), is one of your personal calendars, so Holds didn’t pick it for work."
    }

    public static func otherCalendar(_ title: String) -> String {
        "Colleagues see only your main work calendar. Blocks in \(title) may not show you as busy."
    }

    // MARK: Before the first block

    public static func ready(_ plans: Int) -> String {
        plans == 0 ? "Ready to block your plans" : "Ready to block \(plans) plan\(plans == 1 ? "" : "s")"
    }

    public static func addBlocks(_ count: Int) -> String {
        count == 0 ? "Start Blocking" : "Add \(count) Block\(count == 1 ? "" : "s")"
    }

    public static func colleaguesSee(_ blockTitle: String) -> String {
        "Colleagues see only “\(blockTitle)”."
    }

    // MARK: No way to the work calendar

    public static let cutOffTitle = "Holds isn’t blocking your work calendar"
    public static let cutOffText = "Google signed you out. The blocks already there stay."
    public static let signIn = "Sign In to Google"

    public static func pickCalendar(_ device: String) -> String { "Pick a Calendar on This \(device)" }

    // MARK: Sign out

    public static let signOutTitle = "Sign out of Google?"
    public static let removeAndSignOut = "Remove My Blocks and Sign Out"
    public static let keepAndSignOut = "Sign Out, Keep Blocks"

    public static func signOutText(_ device: String) -> String {
        "Holds will stop blocking your work calendar from this \(device)."
    }

    /// The removal stopped half way: nobody is signed out.
    public static func stillSignedIn(removed: Int, left: Int?) -> String {
        guard let left else { return "Couldn’t reach Google. No blocks were removed and you’re still signed in." }
        let rest = "\(left) block\(left == 1 ? " is" : "s are") still there, so you’re still signed in."
        return removed == 0 ? rest + " Try again." : rest + " Holds is paused. Try again."
    }

    // MARK: Remove all blocks

    public static func removeQuestion(_ count: Int, from place: String) -> String {
        if count == 0 { return "No Holds blocks in \(place)" }
        return count == 1 ? "Remove 1 block from \(place)?" : "Remove \(count) blocks from \(place), including past ones?"
    }

    // MARK: Under the account

    /// Holds picked the calendar and waits for the yes: nothing is written yet.
    public static let waiting = "Holds shows your work meetings. Blocks start when you press the button below."
    public static let signedOut = "Each account needs its own sign-in."

    public static func throughGoogle(_ device: String) -> String {
        "Holds puts your blocks straight into Google. Calendars on this \(device) always work."
    }

    public static func notAnswering(_ device: String) -> String {
        "Holds blocks through this \(device) for now and goes back to Google when it answers."
    }

    public static func otherAccount(_ device: String) -> String {
        "This isn’t the Google account of your work calendar, so Holds blocks through this \(device). "
            + "Sign out, then sign in with your work account."
    }

    public static func throughDevice(_ device: String) -> String {
        "Calendars on this \(device) always work. Accounts let you move meetings and answer invitations."
    }

    public static func expired(_ device: String) -> String {
        "Blocks keep working through this \(device). Until you sign in again, meetings open in Calendar."
    }

    // MARK: Under the account, without a work calendar on the device

    public static let aloneWorking = "Holds shows your work meetings and adds your blocks through Google."
    public static let aloneNotAnswering = "Google isn’t answering. Holds adds blocks again when it does."
    public static let aloneOtherAccount = "This isn’t the account you chose for work, so Holds adds no blocks. "
        + "Sign out, then sign in with your work account."
    public static let aloneSignedOut = "Holds adds no blocks until you sign in again. The blocks already there stay."
}
