import SwiftUI
import SyncCore

/// The words of the card over a day that misses a calendar, the same on the
/// Mac and iPhone.
public extension DayGap {
    var title: String {
        switch self {
        case .noPersonalCalendar: return "No plans to show yet"
        case .noWorkCalendar: return "Holds isn’t blocking your time"
        }
    }

    var text: String {
        switch self {
        case .noPersonalCalendar: return "Pick your personal calendars and your plans show up here."
        case .noWorkCalendar: return "Your plans are all here. Pick a work calendar and colleagues see you as busy."
        }
    }

    var button: String {
        switch self {
        case .noPersonalCalendar: return "Pick Personal Calendars"
        case .noWorkCalendar: return "Pick a Work Calendar"
        }
    }

    /// "2 plans": without a work calendar a plan has no state to name.
    static func plans(_ count: Int) -> String {
        "\(count) \(count == 1 ? "plan" : "plans")"
    }
}

/// The faint sage surface of that card.
public struct DayGapSurface: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    public init(radius: CGFloat) {
        self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        shape
            .fill(dark ? HoldsPalette.rgb(143, 211, 196, 0.09) : HoldsPalette.rgb(94, 156, 145, 0.11))
            .overlay(shape.strokeBorder(dark ? HoldsPalette.rgb(143, 211, 196, 0.4) : HoldsPalette.rgb(63, 133, 119, 0.35),
                                        lineWidth: 0.5))
    }
}
