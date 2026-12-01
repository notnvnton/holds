import SwiftUI

// Build 10A.2 (mockup S10eAccounts, "ok" Anton 2026-12-01 17:32): a
// signed-in account in Settings. The same sage as "Blocked at work", so green
// keeps one meaning in Holds: done, connected.

public extension HoldsPalette {
    /// The check and the ring of a signed-in account.
    static func connected(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? rgb(125, 189, 175) : rgb(63, 133, 119)
    }
}

/// The matte sage card behind a signed-in account.
public struct ConnectedCard: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    public init(radius: CGFloat) {
        self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        shape
            .fill(LinearGradient(
                colors: dark
                    ? [HoldsPalette.rgb(118, 176, 163, 0.20), HoldsPalette.rgb(96, 152, 141, 0.09)]
                    : [HoldsPalette.rgb(104, 160, 148, 0.20), HoldsPalette.rgb(104, 160, 148, 0.08)],
                startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(dark ? HoldsPalette.rgb(143, 211, 196, 0.30) : HoldsPalette.rgb(63, 133, 119, 0.28),
                                        lineWidth: 0.5))
    }
}

/// The check beside the name of a signed-in account.
public struct ConnectedCheck: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    public init(size: CGFloat) {
        self.size = size
    }

    public var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(HoldsPalette.connected(scheme))
            .accessibilityLabel("Signed in")
    }
}
