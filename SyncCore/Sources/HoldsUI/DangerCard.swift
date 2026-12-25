import SwiftUI

public extension HoldsPalette {
    /// Words in the Danger Zone. Darker in light, so they stay readable there.
    static let danger = adaptive(dark: rgb(240, 138, 130), light: rgb(181, 56, 46))
}

/// The faint red card of the Danger Zone.
public struct DangerCard: View {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme

    public init(radius: CGFloat) {
        self.radius = radius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let dark = scheme == .dark
        shape
            .fill(dark ? HoldsPalette.rgb(224, 122, 114, 0.06) : HoldsPalette.rgb(200, 72, 62, 0.05))
            .overlay(shape.strokeBorder(dark ? HoldsPalette.rgb(224, 122, 114, 0.5) : HoldsPalette.rgb(190, 64, 54, 0.5),
                                        lineWidth: 0.5))
    }
}
