import SwiftUI

/// Build 10A.2 (mockup S10dAnswers): how one of Accept, Maybe and Decline is
/// drawn. Only the button of the current answer is anything but `.open`.
public enum AnswerLook: Equatable, Sendable {
    case open
    case going
    case maybe
    case notGoing

    /// Google's word for the answer this button stands for, or nil when the
    /// button is not the chosen one.
    public init(google: String?) {
        switch google {
        case "accepted": self = .going
        case "tentative": self = .maybe
        case "declined": self = .notGoing
        default: self = .open
        }
    }

    /// Green or red, with a light label.
    public var isColoured: Bool { self == .going || self == .notGoing }

    /// One pace for every change of answer, so nothing jumps.
    public static var change: Animation { .easeInOut(duration: 0.28) }
    /// A softer, quicker pace for the finger or the click going down and up.
    public static var press: Animation { .easeOut(duration: 0.14) }
}
