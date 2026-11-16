import SwiftUI

/// Matte macOS-style colors, tuned separately for dark and light appearance.
public enum HoldsPalette {
    public struct Tint {
        public let top: Color
        public let bottom: Color
        public let bar: Color
        public let title: Color
        public let detail: Color
    }

    public static func hold(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(118, 176, 163, 0.40), bottom: rgb(96, 152, 141, 0.24), bar: rgb(125, 189, 175),
                   title: rgb(214, 237, 232), detail: rgb(214, 237, 232, 0.72))
            : Tint(top: rgb(104, 160, 148, 0.30), bottom: rgb(104, 160, 148, 0.17), bar: rgb(94, 156, 145),
                   title: rgb(39, 84, 76), detail: rgb(39, 84, 76, 0.72))
    }

    public static func work(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(132, 150, 204, 0.38), bottom: rgb(112, 130, 186, 0.22), bar: rgb(140, 159, 214),
                   title: rgb(220, 226, 245), detail: rgb(220, 226, 245, 0.72))
            : Tint(top: rgb(120, 138, 194, 0.28), bottom: rgb(120, 138, 194, 0.15), bar: rgb(115, 136, 196),
                   title: rgb(47, 63, 110), detail: rgb(47, 63, 110, 0.72))
    }

    public static func muted(_ scheme: ColorScheme) -> Tint {
        scheme == .dark
            ? Tint(top: rgb(150, 150, 158, 0.26), bottom: rgb(150, 150, 158, 0.14), bar: rgb(150, 150, 158),
                   title: rgb(225, 225, 230), detail: rgb(225, 225, 230, 0.66))
            : Tint(top: rgb(120, 120, 128, 0.20), bottom: rgb(120, 120, 128, 0.10), bar: rgb(130, 130, 138),
                   title: rgb(60, 60, 67), detail: rgb(60, 60, 67, 0.66))
    }

    public static let amber = rgb(217, 168, 96)
    /// A muted red for destructive actions, not the alarm red of errors.
    public static let deleteRed = rgb(214, 104, 96)
    public static let nowRed = rgb(229, 100, 91)

    public static func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
    }
}
