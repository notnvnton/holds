import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension HoldsPalette {
    /// One colour in dark appearance, another in light, chosen by the system
    /// wherever the colour is drawn (build 6D, light theme on iPhone). Unlike
    /// reading `colorScheme`, it also works in a `Canvas` and in static
    /// styles that have no environment of their own.
    public static func adaptive(dark: Color, light: Color) -> Color {
        #if canImport(UIKit)
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
        #elseif canImport(AppKit)
        Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(dark) : NSColor(light)
        })
        #else
        dark
        #endif
    }
}
