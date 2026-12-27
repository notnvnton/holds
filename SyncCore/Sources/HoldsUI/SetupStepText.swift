import SyncCore

/// The words of the setup cards over the day and of the yellow gear, the same
/// on the Mac and iPhone. `device` is "Mac" or "iPhone".
public extension SetupStep {
    static let finish = "Finish Setup"
    static let notNow = "Not Now"

    func title(plans: Int) -> String {
        switch self {
        case .addBlocks: return WorkAccountText.ready(plans)
        case .notifications: return "Get notified before work meetings?"
        }
    }

    func text(plans: Int, on device: String) -> String {
        switch self {
        case .addBlocks:
            if plans == 0 { return "Start and colleagues see you as busy during your plans." }
            return "Add the \(plans == 1 ? "block" : "blocks") and colleagues see you as busy."
        case .notifications:
            return "Calendar on this \(device) can’t see them. Holds can notify you at the times set in Google."
        }
    }

    func button(plans: Int) -> String {
        switch self {
        case .addBlocks: return WorkAccountText.addBlocks(plans)
        case .notifications: return "Notify Me"
        }
    }

    /// When the pointer rests on the yellow gear. One line in the menu bar.
    static func waitingHint(plans: Int) -> String {
        "Holds isn’t blocking yet. Press \(WorkAccountText.addBlocks(plans))."
    }
}
