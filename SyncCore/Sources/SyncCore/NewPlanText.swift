import Foundation

/// "Where should new plans go?", the same on the Mac and iPhone.
public struct NewPlanQuestion: Identifiable, Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// Never answered on any device.
        case first
        /// The calendar chosen for all devices is not on this one.
        case missing(String)
        /// The person is unticking the calendar new plans go to.
        case turningOff(String)
    }

    public let reason: Reason
    public let items: [NewPlanSources.Item]

    public init(reason: Reason, items: [NewPlanSources.Item]) {
        self.reason = reason
        self.items = items
    }

    public var id: String { "\(reason)" }

    public static let step = "One quick question"
    public static let heading = "Where should new plans go?"

    /// `device` is "Mac" or "iPhone".
    public func body(on device: String) -> String {
        switch reason {
        case .first:
            return "Pick a calendar. New plans will start there from now on."
        case .missing(let title):
            return "\(title) isn’t on this \(device). Pick a calendar for the plans you add here."
        case .turningOff(let title):
            return "You’re turning off \(title), and new plans go there now. Pick another calendar for them."
        }
    }

    public var footnote: String {
        switch reason {
        case .first: return "You can still pick another calendar in any plan, or change this in Settings."
        case .missing(let title): return "Your other devices still use \(title)."
        case .turningOff(let title): return "Holds turns off \(title) once you pick. Cancel keeps \(title) on."
        }
    }
}

public enum NewPlanText {
    public static let section = "New plans"
    public static let row = "New plans go to"
    public static let choose = "Choose"
    public static let laterInSettings = "You can change this later in Settings."
    public static let noCalendar = "Choose a writable personal calendar in Settings to add plans."
    /// Siri and Shortcuts can't write a plan before the question is answered.
    public static let openToChoose = "Open Holds to choose where new plans go."

    /// Under the row in Settings. `missing`: the calendar for all devices,
    /// when this one doesn't have it.
    public static func note(chosen: String?, missing: String?, on device: String) -> String {
        switch (chosen, missing) {
        case (let chosen?, let missing?):
            return "\(missing) isn’t on this \(device), so plans you add here go to \(chosen). Your other devices still use \(missing)."
        case (nil, let missing?):
            return "\(missing) isn’t on this \(device). Choose a calendar for the plans you add here."
        case (_?, nil):
            return "Every new plan starts in this calendar. You can pick another one in the plan."
        case (nil, nil):
            return "Holds asks once, when you add your next plan. Or choose now."
        }
    }
}
