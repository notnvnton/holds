import SwiftUI
import SyncCore

/// The working locations of one day as one quiet line above its all-day
/// events: an icon and a word each, no fill, so it never reads as an event.
/// Not a button: a place has nothing to open.
public struct PlaceLine: View {
    let places: [WorkPlace]
    let day: Date
    /// Icons only, for two places in a narrow column; the times show in Day.
    let iconsOnly: Bool
    let size: CGFloat

    @Environment(\.colorScheme) private var scheme

    public init(places: [WorkPlace], day: Date, iconsOnly: Bool = false, size: CGFloat = 11) {
        self.places = places
        self.day = day
        self.iconsOnly = iconsOnly
        self.size = size
    }

    public var body: some View {
        HStack(spacing: iconsOnly ? 5 : 6) {
            ForEach(Array(places.enumerated()), id: \.offset) { index, place in
                if index > 0, !iconsOnly {
                    Text("·")
                }
                let text = iconsOnly ? "" : PlaceText.text(place, on: day)
                HStack(spacing: 3) {
                    Image(systemName: PlaceText.symbol(place.kind))
                        .font(.system(size: size - 1, weight: .medium))
                    if !text.isEmpty {
                        Text(text)
                            .truncationMode(.tail)
                    }
                }
            }
        }
        .font(.system(size: size, weight: .medium))
        .foregroundStyle(Self.ink(scheme))
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(places.map { PlaceText.spoken($0, on: day) }.joined(separator: ", "))
    }

    /// Quieter than a chip, still readable on the window: about 5:1 on
    /// white and on the dark window.
    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? HoldsPalette.rgb(235, 235, 245, 0.72) : HoldsPalette.rgb(60, 60, 67, 0.82)
    }
}

/// "+N" at the end of the all-day row: the events that don't fit it.
public struct MoreChip: View {
    let count: Int
    let size: CGFloat

    @Environment(\.colorScheme) private var scheme

    public init(count: Int, size: CGFloat = 10.5) {
        self.count = count
        self.size = size
    }

    public var body: some View {
        Text("+\(count)")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(scheme == .dark ? HoldsPalette.rgb(235, 235, 245, 0.78) : HoldsPalette.rgb(60, 60, 67, 0.82))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(scheme == .dark ? HoldsPalette.rgb(118, 118, 128, 0.28)
                                                       : HoldsPalette.rgb(118, 118, 128, 0.14)))
            .fixedSize()
            .accessibilityLabel("\(count) more all-day")
    }
}

/// How many all-day chips a day's row shows before "+N": a day alone has
/// room for several, a day in Week for one.
public enum AllDayFit {
    public static func chips(days: Int) -> Int {
        switch days {
        case ...1: return 4
        case 2...3: return 2
        default: return 1
        }
    }
}
